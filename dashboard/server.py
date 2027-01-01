#!/usr/bin/env python3
"""Hermes Life OS – modernes Dashboard-Backend (Flask).

Liefert das gebaute React-Frontend (./dist), reicht die Dashboard-Daten des
internen Upstream-Dienstes (hermes-life-os-web auf 127.0.0.1:18090) durch und
stellt schreibende Check-in-Endpunkte für die lokale Weboberfläche bereit.

Alle Daten bleiben im Container. Es gibt bewusst keine Benutzerverwaltung:
Das Dashboard ist für das Heimnetz gedacht (kein Login, kein Internet-Expose).

Konfiguration (ENV oder CLI-Flags):
  HERMES_DASHBOARD_HOST      Bind-Adresse        (Default: 0.0.0.0)
  HERMES_DASHBOARD_PORT      Port                (Default: 8080)
  HERMES_DASHBOARD_UPSTREAM  Upstream-Basis-URL  (Default: http://127.0.0.1:18090)
  LIFE_OS_PROFILE            optionales Profil   (Default: default)
"""

from __future__ import annotations

import argparse
import json
import os
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

from flask import Flask, jsonify, request, send_from_directory

import lifeos_service as service

BASE_DIR = Path(__file__).resolve().parent
DIST_DIR = BASE_DIR / "dist"

UPSTREAM_URL = os.environ.get("HERMES_DASHBOARD_UPSTREAM", "http://127.0.0.1:18090").rstrip("/")
DEFAULT_HOST = os.environ.get("HERMES_DASHBOARD_HOST", "0.0.0.0")
DEFAULT_PORT = int(os.environ.get("HERMES_DASHBOARD_PORT", "8080"))
PROFILE = (os.environ.get("LIFE_OS_PROFILE") or "").strip() or None

try:
    import importlib.metadata as _md

    UI_VERSION = _md.version("hermes-life-os")
except Exception:  # pragma: no cover
    UI_VERSION = "unknown"

service.set_profile(PROFILE)

app = Flask(__name__, static_folder=None)
app.config["MAX_CONTENT_LENGTH"] = 64 * 1024
try:  # Flask >= 2.2 / 3.x
    app.json.sort_keys = False
except Exception:  # pragma: no cover
    app.config["JSON_SORT_KEYS"] = False

_NO_CACHE_PATHS = frozenset(("/", "/index.html", "/sw.js", "/manifest.webmanifest"))


@app.after_request
def _headers(resp):
    # Persönliche Daten: keine externen Ressourcen, kein Caching der API,
    # gehashte Assets dürfen lange gecacht werden; App-Shell/Worker nie cachen.
    resp.headers.setdefault("X-Content-Type-Options", "nosniff")
    resp.headers.setdefault("Referrer-Policy", "no-referrer")
    resp.headers.setdefault("X-Frame-Options", "SAMEORIGIN")
    resp.headers.setdefault(
        "Content-Security-Policy",
        "default-src 'self'; img-src 'self' data:; style-src 'self' 'unsafe-inline'; "
        "script-src 'self'; connect-src 'self'; font-src 'self'; manifest-src 'self'; "
        "worker-src 'self'; base-uri 'none'; form-action 'none'",
    )
    path = request.path
    if path.startswith("/api/"):
        resp.headers["Cache-Control"] = "no-store"
    elif path.startswith("/assets/"):
        resp.headers["Cache-Control"] = "public, max-age=31536000, immutable"
    elif path in _NO_CACHE_PATHS:
        resp.headers["Cache-Control"] = "no-cache"
    if path == "/sw.js":
        resp.headers["Service-Worker-Allowed"] = "/"
    return resp


def _error(message: str, status: int = 400, code: str = "error"):
    return jsonify({"error": code, "detail": message}), status


@app.errorhandler(404)
def _not_found(_err):
    if request.path.startswith("/api/"):
        return _error("Dieser API-Endpunkt existiert nicht.", 404, "not_found")
    return _error("Nicht gefunden.", 404, "not_found")


@app.errorhandler(405)
def _method_not_allowed(_err):
    return _error("Diese Methode ist für den Endpunkt nicht erlaubt.", 405, "method_not_allowed")


@app.errorhandler(413)
def _too_large(_err):
    return _error("Die Anfrage ist zu groß.", 413, "payload_too_large")


@app.errorhandler(500)
def _server_error(_err):
    if request.path.startswith("/api/"):
        return _error(
            "Im Dashboard ist ein interner Fehler aufgetreten. Bitte im Container das Log prüfen.",
            500,
            "internal_error",
        )
    return "Interner Serverfehler", 500


def _upstream_json(path: str, params: dict) -> dict:
    query = urllib.parse.urlencode({k: v for k, v in params.items() if v is not None})
    url = f"{UPSTREAM_URL}{path}" + (f"?{query}" if query else "")
    req = urllib.request.Request(url, headers={"Accept": "application/json"})
    with urllib.request.urlopen(req, timeout=15) as resp:
        return json.loads(resp.read().decode("utf-8"))


def _clamped_int(raw, default: int, lo: int, hi: int) -> int:
    try:
        value = int(raw)
    except (TypeError, ValueError):
        value = default
    return max(lo, min(value, hi))


def _json_body() -> dict:
    if not request.is_json:
        raise service.ValidationError("Anfragen an diese Schnittstelle müssen JSON senden.")
    body = request.get_json(silent=True)
    if not isinstance(body, dict):
        raise service.ValidationError("Der JSON-Inhalt muss ein Objekt sein.")
    return body


def _after_write(date_raw=None) -> dict:
    """Frischer Tagesstand + letzte Einträge für die direkte UI-Aktualisierung."""
    date = date_raw or service.today_str()
    try:
        day = service.day_summary(date)
    except Exception:
        day = None
    try:
        recent = service.recent_items(days=30, limit=15)
    except Exception:
        recent = []
    return {"day": day, "recent": recent}


# ── Lesende API ─────────────────────────────────────────────────────────────
@app.get("/api/healthz")
def healthz():
    return jsonify(
        {
            "status": "ok",
            "service": "hermes-life-os-dashboard",
            "version": UI_VERSION,
            "upstream": UPSTREAM_URL,
            "aligned": service.available(),
            "writes": service.wrote_available(),
            "profile": PROFILE or "default",
        }
    )


@app.get("/api/dashboard-data")
def dashboard_data():
    days = _clamped_int(request.args.get("days"), 30, 1, 365)
    compare_days = _clamped_int(request.args.get("compare_days"), 7, 1, 90)

    try:
        data = _upstream_json("/api/dashboard-data", {"days": days, "compare_days": compare_days})
    except (urllib.error.URLError, TimeoutError, OSError, ValueError) as exc:
        return (
            jsonify(
                {
                    "error": "upstream_dashboard_unreachable",
                    "detail": "Die Datenquelle im Container antwortet nicht. "
                    "Bitte prüfen, ob hermes-life-os-web läuft.",
                    "technical": str(exc),
                    "upstream": UPSTREAM_URL,
                }
            ),
            502,
        )

    if service.available():
        try:
            data["aligned"] = service.aligned_series(days)
        except Exception as exc:  # pragma: no cover
            data["aligned_error"] = f"{type(exc).__name__}: {exc}"
    else:
        data["aligned_error"] = service.import_error()
    return jsonify(data)


@app.get("/api/day")
def day():
    try:
        return jsonify(service.day_summary(request.args.get("date")))
    except service.ServiceError as exc:
        return _error(str(exc), exc.status, "day_unavailable")


@app.get("/api/recent")
def recent():
    days = _clamped_int(request.args.get("days"), 30, 1, 365)
    limit = _clamped_int(request.args.get("limit"), 15, 1, 50)
    try:
        return jsonify({"items": service.recent_items(days=days, limit=limit)})
    except service.ServiceError as exc:
        return _error(str(exc), exc.status, "recent_unavailable")


# ── Schreibende API (nur eigenes Heimnetz, JSON erzwungen) ──────────────────
@app.post("/api/log")
def log_entry():
    try:
        body = _json_body()
        metric = str(body.get("metric") or "").strip().lower()
        result = service.log_entry(metric, body)
        payload = {**result, **_after_write(result.get("date"))}
        app.logger.info("Check-in gespeichert: %s für %s", metric, result.get("date"))
        return jsonify(payload)
    except service.ServiceError as exc:
        return _error(str(exc), exc.status, "log_failed")


@app.post("/api/delete")
def delete_entry():
    try:
        body = _json_body()
        service.delete_entry(body.get("id"))
        app.logger.info("Eintrag gelöscht")
        return jsonify({"ok": True, "message": "Eintrag gelöscht."})
    except service.ServiceError as exc:
        return _error(str(exc), exc.status, "delete_failed")


@app.post("/api/habit/delete")
def delete_habit():
    try:
        body = _json_body()
        service.delete_habit(body.get("name"))
        app.logger.info("Gewohnheit entfernt")
        return jsonify({"ok": True, "message": "Gewohnheit entfernt."})
    except service.ServiceError as exc:
        return _error(str(exc), exc.status, "habit_delete_failed")


# ── Frontend / PWA ──────────────────────────────────────────────────────────
def _require_dist() -> bool:
    return (DIST_DIR / "index.html").is_file()


@app.get("/")
def index():
    if not _require_dist():
        return _error(
            "Das Frontend wurde noch nicht gebaut. Bitte im Dashboard-Verzeichnis "
            "'npm ci && npm run build' ausführen.",
            503,
            "frontend_not_built",
        )
    return send_from_directory(DIST_DIR, "index.html")


@app.get("/sw.js")
def service_worker():
    target = DIST_DIR / "sw.js"
    if not target.is_file():
        return _error("Service Worker nicht gefunden.", 404, "not_found")
    return send_from_directory(DIST_DIR, "sw.js", mimetype="application/javascript", max_age=0)


@app.get("/manifest.webmanifest")
def manifest():
    target = DIST_DIR / "manifest.webmanifest"
    if not target.is_file():
        return _error("Manifest nicht gefunden.", 404, "not_found")
    return send_from_directory(
        DIST_DIR, "manifest.webmanifest", mimetype="application/manifest+json", max_age=0
    )


@app.get("/<path:path>")
def static_or_spa(path: str):
    if path.startswith("api/"):
        return _error("Dieser API-Endpunkt existiert nicht.", 404, "not_found")
    candidate = (DIST_DIR / path).resolve()
    try:
        candidate.relative_to(DIST_DIR.resolve())
    except ValueError:
        return _error("Nicht gefunden.", 404, "not_found")
    if candidate.is_file():
        return send_from_directory(DIST_DIR, path)
    # Fehlende Assets/Icons nicht als HTML ausliefern (klarer 404 statt MIME-Chaos).
    if path.startswith(("assets/", "icons/")) or path.endswith(
        (".js", ".css", ".png", ".svg", ".ico", ".webmanifest", ".json", ".map", ".woff2")
    ):
        return _error("Datei nicht gefunden.", 404, "not_found")
    if _require_dist():
        return send_from_directory(DIST_DIR, "index.html")
    return _error(
        "Das Frontend wurde noch nicht gebaut. Bitte im Dashboard-Verzeichnis "
        "'npm ci && npm run build' ausführen.",
        503,
        "frontend_not_built",
    )


def main() -> None:
    global UPSTREAM_URL
    parser = argparse.ArgumentParser(description="Hermes Life OS – modernes Dashboard")
    parser.add_argument("--host", default=DEFAULT_HOST)
    parser.add_argument("--port", type=int, default=DEFAULT_PORT)
    parser.add_argument("--upstream", default=UPSTREAM_URL)
    args = parser.parse_args()

    UPSTREAM_URL = args.upstream.rstrip("/")

    if not _require_dist():
        raise SystemExit(
            f"dist/index.html fehlt in {DIST_DIR} – zuerst 'npm ci && npm run build' in dashboard/ ausführen."
        )
    app.run(host=args.host, port=args.port, threaded=True)


if __name__ == "__main__":
    main()
