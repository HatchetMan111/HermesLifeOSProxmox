#!/usr/bin/env python3
"""Hermes Life OS – Modernes Dashboard-Backend (Flask).

Liefert das gebaute React-Frontend (./dist) und reicht die read-only
Dashboard-Daten des Upstream-Dienstes (hermes-life-os-web, intern auf
127.0.0.1:18090) durch. Zusätzlich wird aus denselben lokalen Daten eine
korrekt an die Tage ausgerichtete Metrik-Serie berechnet (aligned), weil
das Upstream-Feld per_metric Lücken nicht abbildet.

Es gibt bewusst keine Schreib-Endpunkte: das Dashboard bleibt read-only,
geloggt wird über CLI/Chat. Alle Daten bleiben im Container.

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

BASE_DIR = Path(__file__).resolve().parent
DIST_DIR = BASE_DIR / "dist"

UPSTREAM_URL = os.environ.get("HERMES_DASHBOARD_UPSTREAM", "http://127.0.0.1:18090").rstrip("/")
DEFAULT_HOST = os.environ.get("HERMES_DASHBOARD_HOST", "0.0.0.0")
DEFAULT_PORT = int(os.environ.get("HERMES_DASHBOARD_PORT", "8080"))
PROFILE = (os.environ.get("LIFE_OS_PROFILE") or "").strip() or None

METRICS = ("mood", "energy", "stress", "sleep", "hydration")

try:
    import importlib.metadata as _md

    UI_VERSION = _md.version("hermes-life-os")
except Exception:  # pragma: no cover
    UI_VERSION = "unknown"

# Upstream-Module für die alignierte Serie. Der Import von web_dashboard legt
# das Paketverzeichnis auf sys.path (wie in den Upstream-Entrypoints), danach
# sind storage/analytics als Geschwistermodule importierbar.
_ALIGNED_OK = False
_ALIGNED_ERR = ""
_hlo_storage = None
_hlo_analytics = None
try:
    import hermes_life_os.web_dashboard as _hlo_web  # noqa: F401

    import analytics as _hlo_analytics  # type: ignore
    import storage as _hlo_storage  # type: ignore

    if PROFILE:
        _hlo_storage.set_active_profile(PROFILE)
    _ALIGNED_OK = True
except Exception as exc:  # pragma: no cover - nur bei kaputtem Upstream-Paket
    _ALIGNED_ERR = f"{type(exc).__name__}: {exc}"

app = Flask(__name__, static_folder=None)
app.config["JSON_SORT_KEYS"] = False


@app.after_request
def _headers(resp):
    # Dashboard zeigt persönliche Daten: keine externen Ressourcen, kein Caching
    # der API, gehashte Assets dürfen lange gecacht werden.
    resp.headers.setdefault("X-Content-Type-Options", "nosniff")
    resp.headers.setdefault("Referrer-Policy", "no-referrer")
    resp.headers.setdefault(
        "Content-Security-Policy",
        "default-src 'self'; img-src 'self' data:; style-src 'self' 'unsafe-inline'; "
        "script-src 'self'; connect-src 'self'; font-src 'self'; base-uri 'none'; form-action 'none'",
    )
    if request.path.startswith("/api/"):
        resp.headers["Cache-Control"] = "no-store"
    elif request.path.startswith("/assets/"):
        resp.headers["Cache-Control"] = "public, max-age=31536000, immutable"
    return resp


def _upstream_json(path: str, params: dict) -> dict:
    query = urllib.parse.urlencode({k: v for k, v in params.items() if v is not None})
    url = f"{UPSTREAM_URL}{path}" + (f"?{query}" if query else "")
    req = urllib.request.Request(url, headers={"Accept": "application/json"})
    with urllib.request.urlopen(req, timeout=15) as resp:
        return json.loads(resp.read().decode("utf-8"))


def _aligned_series(days: int) -> dict:
    """Tages-Durchschnitte pro Metrik, exakt an dates ausgerichtet (None für Lücken)."""
    entries = _hlo_storage.get_recent_memory(days=days)
    daily = _hlo_analytics.daily_averages(entries)
    dates = sorted(daily.keys())
    series = {}
    for metric in METRICS:
        series[metric] = [
            round(float(daily[d][metric]), 3) if metric in daily[d] else None
            for d in dates
        ]
    return {"dates": dates, "series": series, "entry_count": len(entries)}


@app.get("/api/healthz")
def healthz():
    return jsonify(
        {
            "status": "ok",
            "service": "hermes-life-os-dashboard",
            "version": UI_VERSION,
            "upstream": UPSTREAM_URL,
            "aligned": _ALIGNED_OK,
            "profile": PROFILE or "default",
        }
    )


@app.get("/api/dashboard-data")
def dashboard_data():
    try:
        days = int(request.args.get("days", "30"))
    except (TypeError, ValueError):
        days = 30
    days = max(1, min(days, 365))
    try:
        compare_days = int(request.args.get("compare_days", "7"))
    except (TypeError, ValueError):
        compare_days = 7
    compare_days = max(1, min(compare_days, 90))

    try:
        data = _upstream_json("/api/dashboard-data", {"days": days, "compare_days": compare_days})
    except (urllib.error.URLError, TimeoutError, OSError, ValueError) as exc:
        return (
            jsonify(
                {
                    "error": "upstream dashboard unreachable",
                    "detail": str(exc),
                    "upstream": UPSTREAM_URL,
                }
            ),
            502,
        )

    if _ALIGNED_OK:
        try:
            data["aligned"] = _aligned_series(days)
        except Exception as exc:  # pragma: no cover
            data["aligned_error"] = f"{type(exc).__name__}: {exc}"
    else:
        data["aligned_error"] = _ALIGNED_ERR
    return jsonify(data)


@app.get("/")
def index():
    if not (DIST_DIR / "index.html").is_file():
        return (
            jsonify(
                {
                    "error": "frontend not built",
                    "hint": "dist/index.html fehlt – im Repo dashboard/ 'npm ci && npm run build' ausführen",
                }
            ),
            503,
        )
    return send_from_directory(DIST_DIR, "index.html")


@app.get("/<path:path>")
def static_or_spa(path: str):
    if path.startswith("api/"):
        return jsonify({"error": "not found"}), 404
    if path in ("favicon.svg", "favicon.ico", "robots.txt") or path.startswith("assets/"):
        if (DIST_DIR / path).is_file():
            return send_from_directory(DIST_DIR, path)
        return jsonify({"error": "not found"}), 404
    candidate = (DIST_DIR / path).resolve()
    try:
        candidate.relative_to(DIST_DIR.resolve())
    except ValueError:
        return jsonify({"error": "not found"}), 404
    if candidate.is_file():
        return send_from_directory(DIST_DIR, path)
    # SPA-Fallback für unbekannte Routen (z. B. Deep-Links)
    if (DIST_DIR / "index.html").is_file():
        return send_from_directory(DIST_DIR, "index.html")
    return jsonify({"error": "not found"}), 404


def main() -> None:
    global UPSTREAM_URL
    parser = argparse.ArgumentParser(description="Hermes Life OS – modernes Dashboard (read-only)")
    parser.add_argument("--host", default=DEFAULT_HOST)
    parser.add_argument("--port", type=int, default=DEFAULT_PORT)
    parser.add_argument("--upstream", default=UPSTREAM_URL)
    args = parser.parse_args()

    UPSTREAM_URL = args.upstream.rstrip("/")

    if not (DIST_DIR / "index.html").is_file():
        raise SystemExit(
            f"dist/index.html fehlt in {DIST_DIR} – zuerst 'npm ci && npm run build' in dashboard/ ausführen."
        )
    app.run(host=args.host, port=args.port, threaded=True)


if __name__ == "__main__":
    main()
