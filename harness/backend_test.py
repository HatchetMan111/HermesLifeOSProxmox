#!/usr/bin/env python3
"""Backend-Integrationstests für das Hermes-Life-OS-Dashboard.

Läuft gegen das echte Upstream-Paket in einem isolierten HOME (Temp-Verzeichnis)
und prüft Lesen, Schreiben, Validierung, Löschen, Gewohnheiten sowie PWA-/
Static-Auslieferung über den Flask-Testclient.

Aufruf (Python mit flask + hermes-life-os[web,encryption]):
  python harness/backend_test.py
"""

from __future__ import annotations

import json
import os
import shutil
import sys
import tempfile
from datetime import datetime, timedelta
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
HOME = tempfile.mkdtemp(prefix="hlo-backend-test-")
os.environ["HOME"] = HOME
os.environ["HERMES_DASHBOARD_UPSTREAM"] = "http://127.0.0.1:9"
sys.path.insert(0, str(REPO / "dashboard"))

try:
    import server  # noqa: E402
except Exception as exc:  # pragma: no cover
    print(f"FAIL Import: {exc}")
    shutil.rmtree(HOME, ignore_errors=True)
    sys.exit(1)

PASSED = 0
FAILED = 0


def check(label: str, condition: bool, detail: str = "") -> None:
    global PASSED, FAILED
    if condition:
        PASSED += 1
        print(f"  OK  {label}")
    else:
        FAILED += 1
        print(f"  FAIL {label}" + (f" – {detail}" if detail else ""))


def client():
    return server.app.test_client()


def main() -> int:
    c = client()
    clock = server.service._clock
    today = clock.today_str()
    yesterday = (datetime.strptime(today, "%Y-%m-%d") - timedelta(days=1)).strftime("%Y-%m-%d")
    future = (datetime.strptime(today, "%Y-%m-%d") + timedelta(days=5)).strftime("%Y-%m-%d")
    too_old = (datetime.strptime(today, "%Y-%m-%d") - timedelta(days=400)).strftime("%Y-%m-%d")

    r = c.get("/api/healthz")
    body = r.get_json() or {}
    check("healthz 200 + status ok", r.status_code == 200 and body.get("status") == "ok", str(body))
    check("healthz writes/aligned true", body.get("writes") is True and body.get("aligned") is True)

    r = c.get("/api/day")
    body = r.get_json()
    check("day empty", r.status_code == 200 and body["total_entries"] == 0, str(body))
    check("day metrics leer", body["metrics"]["mood"]["count"] == 0 and body["metrics"]["hydration"]["total"] == 0)

    r = c.post("/api/log", json={"metric": "mood", "score": 8})
    body = r.get_json()
    check("mood log", r.status_code == 200 and body["ok"] and body["day"]["metrics"]["mood"]["value"] == 8)
    check("toast message deutsch", "Stimmung gespeichert" in body["message"], body.get("message", ""))

    r = c.post("/api/log", json={"metric": "energy", "level": "high"})
    check("energy log", r.status_code == 200 and r.get_json()["day"]["metrics"]["energy"]["level"] == "high")

    r = c.post("/api/log", json={"metric": "hydration", "glasses": 2})
    check("hydration log", r.status_code == 200 and r.get_json()["day"]["metrics"]["hydration"]["total"] == 2)

    r = c.post("/api/log", json={"metric": "sleep", "hours": 7.5, "quality": 8, "date": yesterday})
    body = r.get_json()
    check("sleep backdated", r.status_code == 200 and body["date"] == yesterday and body["day"]["metrics"]["sleep"]["hours"] == 7.5)

    r = c.post("/api/log", json={"metric": "stress", "score": 3, "note": "Test", "date": yesterday})
    check("stress backdated", r.status_code == 200 and r.get_json()["day"]["metrics"]["stress"]["value"] == 3)

    r = c.post("/api/log", json={"metric": "habit", "habit_name": "Testgewohnheit"})
    body = r.get_json()
    check("habit anlegen+abhaken", r.status_code == 200 and any(h["name"] == "Testgewohnheit" and h["done"] for h in body["day"]["habits"]), str(body.get("message")))

    r = c.get("/api/day")
    body = r.get_json()
    check("total_entries 6", body["total_entries"] == 6, str(body["total_entries"]))

    r = c.get("/api/recent?days=30&limit=20")
    items = (r.get_json() or {}).get("items", [])
    types = sorted(i["type"] for i in items)
    check("recent enthält 5 Typen ohne habit_completion", types == ["energy", "hydration", "mood", "sleep", "stress"], str(types))
    check("recent hydration liefert Zusatzmenge", any(i["type"] == "hydration" and i.get("value") == 2 for i in items))

    # Validierung
    bad_cases = [
        ("unbekannter Typ", {"metric": "nope"}),
        ("mood zu hoch", {"metric": "mood", "score": 11}),
        ("mood nicht ganzzahlig", {"metric": "mood", "score": 7.5}),
        ("energy ungültig", {"metric": "energy", "level": "mega"}),
        ("stress zu niedrig", {"metric": "stress", "score": 0}),
        ("sleep zu lang", {"metric": "sleep", "hours": 40, "quality": 5}),
        ("sleep quality ungültig", {"metric": "sleep", "hours": 7, "quality": 12}),
        ("hydration 0", {"metric": "hydration", "glasses": 0}),
        ("datum Zukunft", {"metric": "mood", "score": 5, "date": future}),
        ("datum zu alt", {"metric": "mood", "score": 5, "date": too_old}),
        ("datum format", {"metric": "mood", "score": 5, "date": "01.01.2027"}),
    ]
    for label, payload in bad_cases:
        r = c.post("/api/log", json=payload)
        check(f"400 {label}", r.status_code == 400 and "detail" in (r.get_json() or {}), f"{r.status_code} {r.get_data(as_text=True)[:120]}")

    r = c.post("/api/log", data="metric=mood&score=1", content_type="application/x-www-form-urlencoded")
    check("400 kein JSON (CSRF-Schutz)", r.status_code == 400)
    check("ungültige Anfragen nicht gespeichert", c.get("/api/day").get_json()["total_entries"] == 6)

    r = c.post("/api/log", json={"metric": "hydration", "glasses": 1})
    body = r.get_json()
    check("hydration +1", body["day"]["metrics"]["hydration"]["total"] == 3)
    # Neuen Wasser-Eintrag löschen -> verknüpfte Zeile wird entfernt, Tagesstand sinkt
    items = c.get("/api/recent?limit=20").get_json()["items"]
    latest_water = next(i for i in items if i["type"] == "hydration" and i["date"] == today)
    r = c.post("/api/delete", json={"id": latest_water["id"]})
    check("delete hydration", r.status_code == 200)
    check("hydration nach Löschen wieder 2", c.get("/api/day").get_json()["metrics"]["hydration"]["total"] == 2)

    r = c.post("/api/delete", json={"id": "deadbeef"})
    check("404 delete unbekannt", r.status_code == 404)
    r = c.post("/api/delete", json={"id": "../etc"})
    check("400 delete ungültige id", r.status_code == 400)

    r = c.post("/api/habit/delete", json={"name": "Testgewohnheit"})
    check("habit löschen", r.status_code == 200 and not c.get("/api/day").get_json()["habits"])
    r = c.post("/api/habit/delete", json={"name": "Testgewohnheit"})
    check("404 habit löschen unbekannt", r.status_code == 404)

    check("unbekannter API-Pfad 404 JSON", c.get("/api/nope").status_code == 404)

    # Ausgelieferte Dateien (nur wenn dist gebaut ist)
    if (REPO / "dashboard" / "dist" / "index.html").is_file():
        r = c.get("/")
        check("GET / 200", r.status_code == 200 and b'id="root"' in r.data)
        check("/ no-cache", r.headers.get("Cache-Control") == "no-cache", r.headers.get("Cache-Control", ""))
        r = c.get("/manifest.webmanifest")
        check("manifest 200 JSON", r.status_code == 200 and (r.get_json() or {}).get("display") == "standalone")
        check("manifest content-type", "manifest+json" in (r.headers.get("Content-Type") or ""), r.headers.get("Content-Type", ""))
        r = c.get("/sw.js")
        check("sw.js 200 + no-cache", r.status_code == 200 and r.headers.get("Cache-Control") == "no-cache")
        for icon in ("icon-192.png", "icon-512.png", "maskable-512.png", "apple-touch-icon.png"):
            r = c.get(f"/icons/{icon}")
            check(f"icon {icon} 200", r.status_code == 200 and r.mimetype == "image/png")
        check("fehlendes Asset 404 (kein SPA-HTML)", c.get("/assets/fehlt.js").status_code == 404)
        check("SPA-Fallback 200", c.get("/irgendeine-route").status_code == 200)
        check("Pfad-Traversal blockiert", c.get("/../server.py").status_code in (404, 403))
        check("CSP gesetzt", "default-src 'self'" in (c.get("/").headers.get("Content-Security-Policy") or ""))
    else:
        print("  SKIP Static/PWA-Checks (dist nicht gebaut)")

    print(f"\nErgebnis: {PASSED} bestanden, {FAILED} fehlgeschlagen")
    return 0 if FAILED == 0 else 1


if __name__ == "__main__":
    try:
        code = main()
    finally:
        shutil.rmtree(HOME, ignore_errors=True)
    sys.exit(code)
