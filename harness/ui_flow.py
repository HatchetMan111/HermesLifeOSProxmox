#!/usr/bin/env python3
"""UI-Kernpfad-Test für das Hermes-Life-OS-Dashboard (Playwright/Chromium).

Testet als normaler Nutzer auf 390×844 (mobil, Touch):
  - Energie, Stimmung, Schlaf, Wasser eintragen (Toast + API-Zustand)
  - Gewohnheit anlegen, abhaken, mit Bestätigung entfernen
  - Tag wechseln (Gestern/Heute)
  - Letzten Eintrag mit Bestätigung löschen
  - Theme wechseln
  - Offline (nur localhost/HTTPS): App-Shell lädt offline, Check-in landet in
    der Outbox und wird nach "online" automatisch nachgesendet

Alle während des Tests erzeugten Einträge/Gewohnheiten werden am Ende über die
API wieder entfernt. Bestehende Daten werden nicht angetastet.

Usage: python3 harness/ui_flow.py [URL]
"""

from __future__ import annotations

import json
import sys
import time
import urllib.error
import urllib.request
from urllib.parse import urljoin, urlparse

try:
    from playwright.sync_api import sync_playwright
except ImportError:  # pragma: no cover
    sys.exit("playwright fehlt (pip install playwright && playwright install chromium)")


def api(base: str, path: str, payload=None):
    url = urljoin(base, path)
    data = None
    headers = {'Accept': 'application/json'}
    if payload is not None:
        data = json.dumps(payload).encode('utf-8')
        headers['Content-Type'] = 'application/json'
    req = urllib.request.Request(url, data=data, headers=headers, method='POST' if payload is not None else 'GET')
    try:
        with urllib.request.urlopen(req, timeout=15) as resp:
            return resp.status, json.loads(resp.read().decode('utf-8'))
    except urllib.error.HTTPError as exc:
        try:
            body = json.loads(exc.read().decode('utf-8'))
        except Exception:
            body = {}
        return exc.code, body


def day(base: str):
    _, body = api(base, '/api/day')
    return body


def recent_ids(base: str):
    _, body = api(base, '/api/recent?days=30&limit=50')
    return {i['id'] for i in body.get('items', [])}, body.get('items', [])


def wait_toast(page, needle: str, timeout: int = 4000):
    page.wait_for_function(
        """(needle) => {
            const t = document.querySelector('.toast');
            return t && t.textContent.includes(needle);
        }""",
        arg=needle,
        timeout=timeout,
    )


def cleanup(base: str, before_ids: set, before_habits: set):
    removed = 0
    _, items = recent_ids(base)
    for item in items:
        if item['id'] not in before_ids:
            status, _ = api(base, '/api/delete', {'id': item['id']})
            removed += status == 200
    d = day(base)
    for habit in d.get('habits', []):
        if habit['name'] not in before_habits:
            status, _ = api(base, '/api/habit/delete', {'name': habit['name']})
            removed += status == 200
    return removed


def main(base: str) -> int:
    checks = []

    def ok(label: str, condition: bool, detail: str = ''):
        checks.append(bool(condition))
        print(('  OK  ' if condition else '  FAIL ') + label + (f' – {detail}' if detail and not condition else ''))

    before_ids, _ = recent_ids(base)
    before_habits = {h['name'] for h in day(base).get('habits', [])}
    test_habit = f'Testgewohnheit {int(time.time()) % 100000}'
    host = urlparse(base).hostname
    secure_local = host in ('localhost', '127.0.0.1')
    console_errors: list[str] = []

    with sync_playwright() as p:
        browser = p.chromium.launch()
        ctx = browser.new_context(
            viewport={'width': 390, 'height': 844},
            is_mobile=True,
            has_touch=True,
            device_scale_factor=3,
            color_scheme='dark',
        )
        page = ctx.new_page()
        page.on(
            'console',
            lambda m: console_errors.append(m.text)
            if m.type == 'error' and 'ERR_INTERNET_DISCONNECTED' not in m.text
            else None,
        )
        page.on('pageerror', lambda e: console_errors.append(str(e)))
        try:
            page.goto(base, wait_until='networkidle', timeout=30000)
            page.wait_for_timeout(600)
            ok('Dashboard geladen', 'Hermes Life OS' in page.title())
            ok('Hauptüberschrift sichtbar', 'Wie geht' in page.locator('h1').inner_text())
            ok('Quick-Check-in sichtbar', page.locator('.checkin-card').is_visible())

            # 1. Energie
            page.locator('.energy-btn', has_text='Hoch').click()
            wait_toast(page, 'Energie gespeichert')
            page.wait_for_timeout(500)
            ok('Energie gespeichert + API high', day(base)['metrics']['energy']['level'] == 'high')

            # 2. Stimmung
            mood_before = day(base)['metrics']['mood']['count']
            page.locator('#mood-range').focus()
            page.keyboard.press('End')
            page.locator('.tile-mood .btn-log').click()
            wait_toast(page, 'Stimmung gespeichert')
            page.wait_for_timeout(500)
            d = day(base)
            ok('Stimmung gespeichert (Zähler +1)', d['metrics']['mood']['count'] == mood_before + 1)
            ok('Stimmungswert 10 übernommen', d['metrics']['mood']['last'] == 10, str(d['metrics']['mood']))

            # 3. Schlaf
            sleep_before = day(base)['metrics']['sleep']['count']
            page.locator('#sleep-hours').fill('8,5')
            page.locator('#sleep-quality').focus()
            page.keyboard.press('End')
            page.keyboard.press('ArrowLeft')
            page.locator('.tile-sleep .btn-log').click()
            wait_toast(page, 'Schlaf gespeichert')
            page.wait_for_timeout(500)
            d = day(base)
            ok('Schlaf gespeichert (Zähler +1)', d['metrics']['sleep']['count'] == sleep_before + 1)
            ok('Schlafwert 8,5 h / 9', d['metrics']['sleep']['last_hours'] == 8.5 and d['metrics']['sleep']['last_quality'] == 9, str(d['metrics']['sleep']))

            # 4. Wasser
            water_before = day(base)['metrics']['hydration']['total']
            page.locator('.water-actions .btn-log').first.click()
            wait_toast(page, 'Wasser gespeichert')
            page.wait_for_timeout(500)
            ok('Wasser +1 gespeichert', day(base)['metrics']['hydration']['total'] == water_before + 1)

            # 5. Gewohnheit anlegen + entfernen (Bestätigung)
            page.locator('#habit-new').fill(test_habit)
            page.locator('.habit-add-btn').click()
            wait_toast(page, test_habit)
            page.wait_for_timeout(500)
            row = page.locator('.habit-row', has_text=test_habit)
            ok('Gewohnheit angelegt', row.count() == 1)
            if row.count():
                ok('Gewohnheit heute erledigt', row.locator('.habit-check').is_disabled())
                row.locator('.habit-remove').click()
                row.locator('.habit-confirm .confirm-danger').click()
                wait_toast(page, 'Gewohnheit entfernt')
                page.wait_for_timeout(500)
                ok('Gewohnheit entfernt', page.locator('.habit-row', has_text=test_habit).count() == 0)

            # 6. Tag wechseln
            page.locator('.day-chips button', has_text='Gestern').click()
            page.wait_for_function("document.querySelector('#checkin-title')?.textContent.includes('Nachtrag')", timeout=5000)
            ok('Gestern-Nachtrag sichtbar', 'Nachtrag für' in page.locator('#checkin-title').inner_text())
            page.locator('.day-chips button', has_text='Heute').click()
            page.wait_for_function("document.querySelector('#checkin-title')?.textContent.includes('Heute festhalten')", timeout=5000)
            ok('Zurück zu Heute', 'Heute festhalten' in page.locator('#checkin-title').inner_text())

            # 7. Letzten Eintrag löschen (Bestätigung)
            _, items_before = recent_ids(base)
            if items_before:
                target_id = items_before[0]['id']
                page.locator('.recent-row').first.locator('.recent-delete').click()
                page.locator('.recent-row').first.locator('.confirm-danger').click()
                wait_toast(page, 'Eintrag gelöscht')
                page.wait_for_timeout(700)
                ids_after, _ = recent_ids(base)
                ok('Eintrag gelöscht', target_id not in ids_after)
            else:
                ok('Eintrag löschen', False, 'keine Einträge vorhanden')

            # 8. Theme
            theme_before = page.evaluate("document.documentElement.dataset.theme")
            page.locator('.topbar .icon-btn').click()
            page.wait_for_timeout(200)
            theme_after = page.evaluate("document.documentElement.dataset.theme")
            ok('Theme gewechselt', theme_before != theme_after, f'{theme_before}→{theme_after}')

            # 9. Offline (nur Secure Context / localhost)
            if secure_local:
                page.evaluate("navigator.serviceWorker.ready.then(() => true)")
                page.reload(wait_until='networkidle')
                page.wait_for_timeout(500)
                ok('Service Worker aktiv', page.evaluate("!!navigator.serviceWorker.controller"))
                ctx.set_offline(True)
                page.reload(wait_until='domcontentloaded')
                page.wait_for_selector('.offline-banner', timeout=6000)
                page.wait_for_timeout(500)
                ok('Offline-Banner sichtbar', page.locator('.offline-banner').is_visible())
                water_offline = day(base)['metrics']['hydration']['total']
                page.locator('.water-actions .btn-log').first.click()
                wait_toast(page, 'Offline gespeichert')
                outbox = page.evaluate("localStorage.getItem('hermes-outbox-v1') || '[]'")
                ok('Check-in offline vorgemerkt', len(json.loads(outbox)) >= 1)
                ctx.set_offline(False)
                wait_toast(page, 'nachgesendet', timeout=8000)
                page.wait_for_timeout(1300)
                outbox_after = page.evaluate("localStorage.getItem('hermes-outbox-v1') || '[]'")
                ok('Outbox nach online geleert', len(json.loads(outbox_after)) == 0)
                ok('Offline-Eintrag nachgesendet', day(base)['metrics']['hydration']['total'] == water_offline + 1)
                ok('Offline-Banner verschwunden', page.locator('.offline-banner').count() == 0)
            else:
                print('  SKIP Offline-Test (LAN-HTTP ist kein Secure Context)')

            ok('Keine unerwarteten Konsolenfehler', not console_errors, ' | '.join(console_errors[:3]))
        finally:
            ctx.close()
            browser.close()
            removed = cleanup(base, before_ids, before_habits)
            print(f'  (Testdaten aufgeräumt: {removed} Einträge)')

    all_ok = all(checks)
    print('FLOW_ALL_OK=' + ('true' if all_ok else 'false'))
    return 0 if all_ok else 1


if __name__ == '__main__':
    target = sys.argv[1] if len(sys.argv) > 1 else 'http://127.0.0.1:18081/'
    if not target.endswith('/'):
        target += '/'
    sys.exit(main(target))
