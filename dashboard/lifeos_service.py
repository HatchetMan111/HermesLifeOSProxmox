"""Fachlogik für das Hermes-Life-OS-Dashboard.

Kapselt alle Zugriffe auf das Upstream-Paket (Storage, Analytics, Tools):
- Lesen: Tageszusammenfassung, letzte Einträge, ausgerichtete Metrik-Serien
- Schreiben: validierte Check-ins (Stimmung, Energie, Stress, Schlaf, Wasser,
  Gewohnheit) und Löschen eigener Einträge

Die Upstream-Module sind flache Geschwistermodule im Paketverzeichnis; der
Import von ``hermes_life_os.web_dashboard`` legt dieses Verzeichnis auf
``sys.path`` (gleiches Muster wie in den Upstream-Entrypoints).
"""

from __future__ import annotations

import re
import threading
from datetime import datetime, timedelta
from typing import Any, Dict, List, Optional

try:  # Side-Effect: Paketverzeichnis für die flachen Upstream-Imports auf sys.path
    import hermes_life_os.web_dashboard as _web_dashboard  # noqa: F401

    import analytics as _analytics  # type: ignore
    import clock as _clock  # type: ignore
    import storage as _storage  # type: ignore
    import tools as _tools  # type: ignore

    _IMPORT_ERROR = ""
except Exception as exc:  # pragma: no cover - nur bei defektem Upstream-Paket
    _analytics = None
    _clock = None
    _storage = None
    _tools = None
    _IMPORT_ERROR = f"{type(exc).__name__}: {exc}"

METRICS = ("mood", "energy", "stress", "sleep", "hydration")
ENERGY_LEVELS = {"low": ("Niedrig", 1.0), "medium": ("Mittel", 2.0), "high": ("Hoch", 3.0)}
_TRACKED_TYPES = frozenset(("mood", "energy", "stress", "sleep", "hydration"))
_ID_RE = re.compile(r"^[A-Za-z0-9_-]{1,64}$")

_WRITE_LOCK = threading.Lock()


class ServiceError(Exception):
    """Fehler mit HTTP-Status und verständlicher deutscher Meldung."""

    status = 400


class ValidationError(ServiceError):
    status = 400


class NotFoundError(ServiceError):
    status = 404


class ServiceUnavailable(ServiceError):
    status = 503


def available() -> bool:
    return bool(_storage is not None and _tools is not None and _clock is not None)


def wrote_available() -> bool:
    return available()


def import_error() -> str:
    return _IMPORT_ERROR


def set_profile(profile: Optional[str]) -> None:
    if profile and _storage is not None:
        _storage.set_active_profile(profile)


def today_str() -> str:
    if _clock is not None:
        return _clock.today_str()
    return datetime.now().strftime("%Y-%m-%d")


def _require_available() -> None:
    if not available():
        raise ServiceUnavailable(
            "Die Datenquelle von Hermes Life OS ist nicht verfügbar. "
            "Bitte im Container prüfen, ob das Paket vollständig installiert ist."
        )


# ── Validierung ─────────────────────────────────────────────────────────────
def _validate_date(raw: Any) -> str:
    today = today_str()
    if raw is None or str(raw).strip() == "":
        return today
    text = str(raw).strip()
    try:
        chosen = datetime.strptime(text, "%Y-%m-%d").date()
    except ValueError:
        raise ValidationError("Das Datum muss im Format JJJJ-MM-TT angegeben werden.")
    today_d = datetime.strptime(today, "%Y-%m-%d").date()
    if chosen > today_d:
        raise ValidationError("Das Datum darf nicht in der Zukunft liegen.")
    if (today_d - chosen).days > 365:
        raise ValidationError("Das Datum darf höchstens 365 Tage zurückliegen.")
    return chosen.isoformat()


def _parse_int(raw: Any, label: str, lo: int, hi: int) -> int:
    if isinstance(raw, bool) or raw is None:
        raise ValidationError(f"{label} fehlt oder ist ungültig.")
    try:
        num = float(str(raw).replace(",", "."))
    except (TypeError, ValueError):
        raise ValidationError(f"{label} muss eine ganze Zahl sein.")
    if not num.is_integer():
        raise ValidationError(f"{label} muss eine ganze Zahl sein.")
    value = int(num)
    if not lo <= value <= hi:
        raise ValidationError(f"{label} muss zwischen {lo} und {hi} liegen.")
    return value


def _parse_float(raw: Any, label: str, lo: float, hi: float) -> float:
    if isinstance(raw, bool) or raw is None:
        raise ValidationError(f"{label} fehlt oder ist ungültig.")
    try:
        value = float(str(raw).replace(",", "."))
    except (TypeError, ValueError):
        raise ValidationError(f"{label} muss eine Zahl sein.")
    if value != value or value in (float("inf"), float("-inf")) or not lo <= value <= hi:
        raise ValidationError(f"{label} muss zwischen {lo:g} und {hi:g} liegen.")
    return round(value, 2)


def _clean_text(raw: Any, max_len: int = 200) -> str:
    if raw is None:
        return ""
    text = re.sub(r"[\x00-\x1f\x7f]+", " ", str(raw)).strip()
    return text[:max_len]


def _for_date(date: str) -> str:
    """' für den 21.12.2026' bei Nachtrag, leer für heute."""
    if date == today_str():
        return ""
    return f" für den {datetime.strptime(date, '%Y-%m-%d').strftime('%d.%m.%Y')}"


def _stamp(date: str) -> Dict[str, str]:
    # Gleiche Konvention wie Upstream: nachgetragene Einträge landen mittags UTC
    # am gewählten Tag, damit Tages-Auswertungen sie korrekt zuordnen.
    if date == today_str():
        return {}
    return {"timestamp": f"{date}T12:00:00Z"}


def _entry_date(entry: Dict[str, Any]) -> str:
    ts = str(entry.get("timestamp", ""))
    return ts[:10] if re.match(r"^\d{4}-\d{2}-\d{2}", ts) else ""


def _hydration_state() -> Dict[str, Any]:
    if _storage is None:
        return {"log": [], "goal": 8}
    try:
        data = _storage.load_hydration()
        if isinstance(data, dict):
            return data
    except Exception:
        pass
    return {"log": [], "goal": 8}


def _hydration_rows_by_id() -> Dict[str, Dict[str, Any]]:
    rows = _hydration_state().get("log", [])
    if not isinstance(rows, list):
        return {}
    return {str(r.get("id")): r for r in rows if isinstance(r, dict) and r.get("id")}


def _goal_from_state(state: Dict[str, Any]) -> int:
    try:
        goal = int(state.get("goal", 8))
        return goal if 1 <= goal <= 30 else 8
    except (TypeError, ValueError):
        return 8


# ── Lesen ───────────────────────────────────────────────────────────────────
def aligned_series(days: int) -> Dict[str, Any]:
    """Tages-Durchschnitte pro Metrik, exakt an dates ausgerichtet (None für Lücken)."""
    _require_available()
    entries = _storage.get_recent_memory(days=days)
    daily = _analytics.daily_averages(entries)
    dates = sorted(daily.keys())
    series: Dict[str, List[Optional[float]]] = {}
    for metric in METRICS:
        series[metric] = [
            round(float(daily[d][metric]), 3) if metric in daily[d] else None
            for d in dates
        ]
    return {"dates": dates, "series": series, "entry_count": len(entries)}


def day_summary(date_raw: Any = None) -> Dict[str, Any]:
    """Was an einem Tag erfasst wurde – Basis für die Check-in-Kacheln."""
    _require_available()
    date = _validate_date(date_raw)
    today = today_str()
    all_entries = _storage.get_all_memory()
    day_entries = [e for e in all_entries if _entry_date(e) == date]

    def avg(values: List[float]) -> Optional[float]:
        return round(sum(values) / len(values), 2) if values else None

    mood_vals = []
    mood_last = None
    stress_vals = []
    stress_last = None
    energy_vals = []
    energy_level = None
    sleep_hours: List[float] = []
    sleep_quality: List[float] = []
    sleep_last_hours = None
    sleep_last_quality = None
    habits_done = set()

    for entry in day_entries:
        etype = entry.get("type")
        if etype == "mood":
            try:
                score = float(entry.get("score"))
            except (TypeError, ValueError):
                continue
            mood_vals.append(score)
            mood_last = score
        elif etype == "stress":
            try:
                score = float(entry.get("score"))
            except (TypeError, ValueError):
                continue
            stress_vals.append(score)
            stress_last = score
        elif etype == "energy":
            level = str(entry.get("level") or "").lower()
            if level in ENERGY_LEVELS:
                energy_vals.append(ENERGY_LEVELS[level][1])
                energy_level = level
        elif etype == "sleep":
            try:
                hours = float(entry.get("hours"))
            except (TypeError, ValueError):
                hours = None
            if hours is not None:
                sleep_hours.append(hours)
                sleep_last_hours = hours
            try:
                quality = float(entry.get("quality"))
            except (TypeError, ValueError):
                quality = None
            if quality is not None:
                sleep_quality.append(quality)
                sleep_last_quality = quality
        elif etype == "habit_completion" and entry.get("completed"):
            name = str(entry.get("habit") or entry.get("content") or "").strip().lower()
            if name:
                habits_done.add(name)

    hydration_state = _hydration_state()
    rows = hydration_state.get("log", [])
    if not isinstance(rows, list):
        rows = []
    day_rows = [r for r in rows if isinstance(r, dict) and r.get("date") == date]
    hydration_total = 0
    for row in day_rows:
        try:
            hydration_total += int(row.get("glasses") or 0)
        except (TypeError, ValueError):
            continue
    hydration_goal = _goal_from_state(hydration_state)

    habits: List[Dict[str, Any]] = []
    try:
        raw_habits = _storage.load_habits()
    except Exception:
        raw_habits = []
    for habit in raw_habits if isinstance(raw_habits, list) else []:
        if not isinstance(habit, dict):
            continue
        name = str(habit.get("name") or "").strip()
        if not name:
            continue
        habits.append(
            {
                "name": name,
                "streak": int(habit.get("streak") or 0),
                "best_streak": int(habit.get("best_streak") or 0),
                "done": name.lower() in habits_done,
            }
        )

    return {
        "date": date,
        "today": today,
        "total_entries": len(all_entries),
        "metrics": {
            "mood": {"value": avg(mood_vals), "last": mood_last, "count": len(mood_vals)},
            "energy": {
                "value": avg(energy_vals),
                "level": energy_level,
                "count": len(energy_vals),
            },
            "stress": {"value": avg(stress_vals), "last": stress_last, "count": len(stress_vals)},
            "sleep": {
                "hours": avg(sleep_hours),
                "quality": avg(sleep_quality),
                "last_hours": sleep_last_hours,
                "last_quality": sleep_last_quality,
                "count": len(sleep_hours) or len(sleep_quality),
            },
            "hydration": {
                "total": hydration_total,
                "goal": hydration_goal,
                "count": len(day_rows),
            },
        },
        "habits": habits,
    }


def recent_items(days: int = 30, limit: int = 20) -> List[Dict[str, Any]]:
    """Letzte Check-ins als schlanke, UI-fertige Liste (neueste zuerst)."""
    _require_available()
    entries = _storage.get_recent_memory(days=days)
    rows_by_id = _hydration_rows_by_id()
    items: List[Dict[str, Any]] = []
    for entry in entries:
        etype = entry.get("type")
        if etype not in _TRACKED_TYPES:
            continue
        entry_id = str(entry.get("id") or "")
        ts = str(entry.get("timestamp") or "")
        if not entry_id or not ts:
            continue
        item: Dict[str, Any] = {"id": entry_id, "type": etype, "date": ts[:10], "timestamp": ts}
        if etype == "mood":
            item["value"] = entry.get("score")
            content = str(entry.get("content") or "")
            if content and not re.match(r"^Stimmung \d+(\.\d+)?/10$", content):
                item["note"] = content
        elif etype == "energy":
            item["level"] = str(entry.get("level") or "").lower()
        elif etype == "stress":
            item["value"] = entry.get("score")
            content = str(entry.get("content") or "")
            if content and content not in ("stress logged", "Check-in"):
                item["note"] = content
        elif etype == "sleep":
            item["value"] = entry.get("hours")
            item["quality"] = entry.get("quality")
        elif etype == "hydration":
            row = rows_by_id.get(str(entry.get("log_id") or ""))
            item["value"] = row.get("glasses") if row else entry.get("glasses")
            item["total"] = entry.get("glasses")
            item["time"] = row.get("time") if row and row.get("time") else ""
        items.append(item)

    items.reverse()  # Datei-Reihenfolge ist älteste → neueste; bei gleichem ts stabil
    items.sort(key=lambda it: it.get("timestamp", ""), reverse=True)
    return items[:limit]


# ── Schreiben ───────────────────────────────────────────────────────────────
def log_entry(metric: str, payload: Dict[str, Any]) -> Dict[str, Any]:
    """Validierten Check-in schreiben. Gibt Meldung + Datum zurück."""
    _require_available()
    metric_key = str(metric or "").strip().lower()
    date = _validate_date(payload.get("date"))
    today = today_str()
    suffix = _for_date(date)

    if metric_key == "mood":
        score = _parse_int(payload.get("score"), "Die Stimmung", 1, 10)
        note = _clean_text(payload.get("note"), 200)
        content = note or f"Stimmung {score}/10"
        tool_input = {"type": "mood", "content": content, "score": score, **_stamp(date)}
        message = f"Stimmung gespeichert{suffix}."
    elif metric_key == "energy":
        level = str(payload.get("level") or "").strip().lower()
        if level not in ENERGY_LEVELS:
            raise ValidationError("Bitte eine Energie-Stufe wählen (niedrig, mittel oder hoch).")
        label = ENERGY_LEVELS[level][0]
        tool_input = {
            "type": "energy",
            "content": f"Energie {label}",
            "level": level,
            **_stamp(date),
        }
        message = f"Energie gespeichert{suffix}."
    elif metric_key == "stress":
        score = _parse_int(payload.get("score"), "Das Stress-Level", 1, 10)
        note = _clean_text(payload.get("note"), 200)
        _run_tool_locked("log_stress", {"score": score, "trigger": note, "date": date})
        return {"ok": True, "message": f"Stress gespeichert{suffix}.", "date": date}
    elif metric_key == "sleep":
        hours = _parse_float(payload.get("hours"), "Die Schlafdauer", 0.5, 16)
        quality = _parse_int(payload.get("quality"), "Die Erholung", 1, 10)
        _run_tool_locked("log_sleep", {"hours": hours, "quality": quality, "date": date})
        return {"ok": True, "message": f"Schlaf gespeichert{suffix}.", "date": date}
    elif metric_key == "hydration":
        glasses = _parse_int(payload.get("glasses"), "Die Anzahl Gläser", 1, 20)
        _run_tool_locked("log_hydration", {"glasses": glasses, "date": date})
        return {"ok": True, "message": f"Wasser gespeichert{suffix}.", "date": date}
    elif metric_key == "habit":
        name = _clean_text(payload.get("habit_name"), 60)
        if not name:
            raise ValidationError("Bitte einen Namen für die Gewohnheit angeben.")
        result = _run_tool_locked(
            "update_habit", {"habit_name": name, "completed": True, "date": date}
        )
        if "already checked in" in result:
            message = f"„{name}“ ist{suffix or ' für diesen Tag'} schon abgehakt."
        else:
            match = re.search(r"streak (\d+) days", result)
            if match:
                days = int(match.group(1))
                message = f"„{name}“ abgehakt – {days} {'Tag' if days == 1 else 'Tage'} in Folge."
            else:
                message = f"„{name}“ abgehakt."
        return {"ok": True, "message": message, "date": date}
    else:
        raise ValidationError("Unbekannter Eintragstyp.")

    # rememberbasierte Metriken (mood, energy)
    result = _run_tool_locked("remember", tool_input)
    if result.startswith("Not "):
        raise ServiceError("Eintrag konnte nicht gespeichert werden.")
    return {"ok": True, "message": message, "date": date}


def _run_tool_locked(tool_name: str, tool_input: Dict[str, Any]) -> str:
    with _WRITE_LOCK:
        result = _tools.dispatch_tool(tool_name, tool_input)
    text = str(result or "")
    if text.startswith("Not "):
        raise ValidationError("Eingabe wurde nicht akzeptiert: " + text)
    return text


def delete_entry(entry_id: Any) -> None:
    """Einen eigenen Eintrag (inkl. verknüpfter Tracker-Zeile) löschen."""
    _require_available()
    entry_id_str = str(entry_id or "").strip()
    if not _ID_RE.match(entry_id_str):
        raise ValidationError("Ungültige Eintrags-ID.")
    with _WRITE_LOCK:
        result = str(_tools.dispatch_tool("delete_entry", {"entry_id": entry_id_str}) or "")
    if not result.startswith("Deleted entry"):
        raise NotFoundError("Der Eintrag wurde nicht gefunden – vielleicht wurde er schon gelöscht.")


def delete_habit(habit_name: Any) -> None:
    _require_available()
    name = _clean_text(habit_name, 60)
    if not name:
        raise ValidationError("Bitte einen Namen für die Gewohnheit angeben.")
    with _WRITE_LOCK:
        result = str(_tools.dispatch_tool("delete_habit", {"habit_name": name}) or "")
    if "deleted" not in result.lower():
        raise NotFoundError("Die Gewohnheit wurde nicht gefunden.")
