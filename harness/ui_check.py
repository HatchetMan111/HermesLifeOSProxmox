#!/usr/bin/env python3
"""UI-, Mobile-, Desktop- und PWA-Check für das Hermes-Life-OS-Dashboard.

Prüft mit Playwright/Chromium:
  Mobile (is_mobile, has_touch, DPR 3) über 320–430 px:
    - kein horizontales Scrollen/Verschieben der Seite
    - html/body: overflow-x clip, overscroll-behavior-x none
    - sichtbare input/select/textarea: font-size >= 16 px
    - interaktive Ziele mindestens 40 px hoch
    - keine Überläufer, keine Konsolen-/Page-Fehler
  Desktop über 768 / 1024 / 1280 / 1440 / 1920 px:
    - kein horizontales Scrollen, keine Überläufer
    - sichtbarer Tastatur-Fokus (:focus-visible)
  PWA:
    - Manifest verlinkt und 200, standalone, Icons 192/512/maskable laden
    - apple-touch-icon 180x180, theme-color, viewport-fit=cover
    - Service Worker auf localhost/HTTPS aktiv, sonst als LAN-HTTP-Hinweis
    - keine externen Requests (alles lokal)

Usage:
  python3 harness/ui_check.py [URL] [--screens DIR]
Exit-Code 0 = alle Checks grün.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

try:
    from playwright.sync_api import sync_playwright
except ImportError:  # pragma: no cover
    sys.exit("playwright fehlt (pip install playwright && playwright install chromium)")

MOBILE_WIDTHS = (320, 360, 375, 390, 414, 430)
DESKTOP_WIDTHS = (768, 1024, 1280, 1440, 1920)

LAYOUT_JS = """() => {
  const de = document.documentElement;
  const body = document.body;
  const innerW = window.innerWidth;
  const inScroller = (el) => {
    let p = el.parentElement;
    while (p && p !== document.body) {
      const cs = getComputedStyle(p);
      if (['auto', 'scroll', 'contain'].includes(cs.overflowX) &&
          p.scrollWidth > p.clientWidth + 1) return true;
      p = p.parentElement;
    }
    return false;
  };
  const overflowers = [];
  for (const el of document.querySelectorAll('body *')) {
    const r = el.getBoundingClientRect();
    if (r.width === 0 || r.height === 0) continue;
    const cs = getComputedStyle(el);
    if (cs.visibility === 'hidden' || cs.display === 'none') continue;
    if ((r.right > innerW + 0.5 || r.left < -0.5) && !inScroller(el)) {
      overflowers.push(
        el.tagName.toLowerCase() +
        (el.id ? '#' + el.id : '') +
        (typeof el.className === 'string' && el.className.trim()
          ? '.' + el.className.trim().split(/\\s+/).slice(0, 2).join('.')
          : '') +
        ` [${Math.round(r.left)}..${Math.round(r.right)}]`
      );
    }
  }
  const inputs = [];
  for (const el of document.querySelectorAll('input, select, textarea')) {
    const cs = getComputedStyle(el);
    if (cs.display === 'none' || cs.visibility === 'hidden') continue;
    const r = el.getBoundingClientRect();
    if (r.width === 0 || r.height === 0) continue;
    inputs.push({ tag: el.tagName.toLowerCase(), fontSize: parseFloat(cs.fontSize) });
  }
  const smallTargets = [];
  for (const el of document.querySelectorAll('button, a[href], [role="button"]')) {
    const cs = getComputedStyle(el);
    if (cs.display === 'none' || cs.visibility === 'hidden') continue;
    const r = el.getBoundingClientRect();
    if (r.width === 0 || r.height === 0) continue;
    if (r.height < 40 - 0.5) {
      smallTargets.push(
        el.tagName.toLowerCase() +
        (el.getAttribute('aria-label') ? `[${el.getAttribute('aria-label')}]` : '') +
        ` h=${Math.round(r.height)}`
      );
    }
  }
  window.scrollTo(200, 0);
  return {
    innerWidth: innerW,
    docScrollWidth: de.scrollWidth,
    bodyScrollWidth: body.scrollWidth,
    scrollX: window.scrollX,
    docOverflowX: getComputedStyle(de).overflowX,
    bodyOverflowX: getComputedStyle(body).overflowX,
    bodyOverscrollX: getComputedStyle(body).overscrollBehaviorX,
    overflowers: overflowers.slice(0, 8),
    inputs,
    smallTargets: smallTargets.slice(0, 8),
    h1: document.querySelector('h1')?.textContent || '',
    title: document.title,
  };
}"""

PWA_JS = """async () => {
  const problems = [];
  const manifestLink = document.querySelector('link[rel="manifest"]');
  if (!manifestLink) problems.push('manifest-Link fehlt');
  let manifest = null;
  if (manifestLink) {
    const url = new URL(manifestLink.getAttribute('href'), location.origin).href;
    try {
      const res = await fetch(url, { cache: 'no-store' });
      if (!res.ok) problems.push(`manifest HTTP ${res.status}`);
      else manifest = await res.json();
    } catch (e) {
      problems.push('manifest nicht ladbar: ' + e);
    }
  }
  if (manifest) {
    for (const key of ['name', 'short_name', 'start_url']) {
      if (!manifest[key]) problems.push(`manifest.${key} fehlt`);
    }
    if (manifest.display !== 'standalone') problems.push('manifest.display != standalone');
    for (const key of ['theme_color', 'background_color']) {
      if (!manifest[key]) problems.push(`manifest.${key} fehlt`);
    }
    const icons = Array.isArray(manifest.icons) ? manifest.icons : [];
    const has = (size, purpose) =>
      icons.some(i => i.sizes === size && (i.purpose || 'any').split(/\\s+/).includes(purpose));
    if (!has('192x192', 'any')) problems.push('Icon 192x192 fehlt');
    if (!has('512x512', 'any')) problems.push('Icon 512x512 fehlt');
    if (!has('512x512', 'maskable')) problems.push('Icon maskable 512x512 fehlt');
    const loadImg = (src) => new Promise(resolve => {
      const img = new Image();
      img.onload = () => resolve({ ok: true, w: img.naturalWidth, h: img.naturalHeight });
      img.onerror = () => resolve({ ok: false });
      img.src = new URL(src, location.origin).href;
    });
    for (const icon of icons) {
      const loaded = await loadImg(icon.src);
      if (!loaded.ok) problems.push(`Icon nicht ladbar: ${icon.src}`);
      else if (icon.sizes && /^\\d+x\\d+$/.test(icon.sizes)) {
        const [w, h] = icon.sizes.split('x').map(Number);
        if (loaded.w !== w || loaded.h !== h) problems.push(`Icon ${icon.src}: ${loaded.w}x${loaded.h} statt ${w}x${h}`);
      }
    }
  }
  const touch = document.querySelector('link[rel="apple-touch-icon"]');
  if (!touch) problems.push('apple-touch-icon fehlt');
  else {
    if (!(touch.getAttribute('sizes') || '').includes('180x180')) problems.push('apple-touch-icon ohne 180x180');
    const loaded = await new Promise(resolve => {
      const img = new Image();
      img.onload = () => resolve({ ok: true, w: img.naturalWidth, h: img.naturalHeight });
      img.onerror = () => resolve({ ok: false });
      img.src = new URL(touch.getAttribute('href'), location.origin).href;
    });
    if (!loaded.ok) problems.push('apple-touch-icon nicht ladbar');
    else if (loaded.w !== 180 || loaded.h !== 180) problems.push(`apple-touch-icon ${loaded.w}x${loaded.h}`);
  }
  if (!document.querySelector('meta[name="theme-color"]')) problems.push('theme-color fehlt');
  const vp = document.querySelector('meta[name="viewport"]')?.getAttribute('content') || '';
  if (!vp.includes('viewport-fit=cover')) problems.push('viewport-fit=cover fehlt');
  if (document.querySelector('meta[name="apple-mobile-web-app-capable"]')?.getAttribute('content') !== 'yes') {
    problems.push('apple-mobile-web-app-capable fehlt');
  }
  const external = performance.getEntriesByType('resource')
    .map(e => e.name)
    .filter(n => { try { return new URL(n).origin !== location.origin; } catch { return false; } });
  if (external.length) problems.push('externe Requests: ' + external.slice(0, 3).join(', '));
  let sw = 'skipped-insecure-context';
  const secure = location.protocol === 'https:' || ['localhost', '127.0.0.1'].includes(location.hostname);
  if (secure) {
    try {
      const swRes = await fetch('/sw.js', { cache: 'no-store' });
      if (!swRes.ok) problems.push(`sw.js HTTP ${swRes.status}`);
      const reg = await Promise.race([
        navigator.serviceWorker.ready,
        new Promise(resolve => setTimeout(() => resolve(null), 6000)),
      ]);
      sw = reg && reg.active ? 'active' : 'timeout';
      if (sw !== 'active') problems.push('Service Worker nicht aktiv');
    } catch (e) {
      sw = 'error';
      problems.push('Service Worker Fehler: ' + e);
    }
  }
  return {
    ok: problems.length === 0,
    problems,
    sw,
    manifestName: manifest?.name || '',
    iconCount: Array.isArray(manifest?.icons) ? manifest.icons.length : 0,
  };
}"""


def open_page(browser, url, width, height, mobile, color_scheme='dark'):
    ctx = browser.new_context(
        viewport={'width': width, 'height': height},
        is_mobile=mobile,
        has_touch=mobile,
        device_scale_factor=3 if mobile else 1,
        color_scheme=color_scheme,
    )
    page = ctx.new_page()
    errors = []
    bad_responses = []

    def on_console(msg):
        if msg.type == 'error':
            errors.append(msg.text)

    def on_response(res):
        if res.status >= 400:
            bad_responses.append(f"{res.status} {res.url}")

    page.on('console', on_console)
    page.on('pageerror', lambda e: errors.append(str(e)))
    page.on('response', on_response)
    page.goto(url, wait_until='networkidle', timeout=30000)
    page.wait_for_timeout(450)
    return ctx, page, errors, bad_responses


def check_view(browser, url, width, mobile, shots=None, shots_prefix='mobile'):
    height = 844 if mobile else 900
    ctx, page, errors, bad_responses = open_page(browser, url, width, height, mobile)
    res = page.evaluate(LAYOUT_JS)
    problems = []
    if res['docScrollWidth'] > res['innerWidth']:
        problems.append(f"document.scrollWidth {res['docScrollWidth']} > {res['innerWidth']}")
    if res['bodyScrollWidth'] > res['innerWidth']:
        problems.append(f"body.scrollWidth {res['bodyScrollWidth']} > {res['innerWidth']}")
    if res['scrollX'] != 0:
        problems.append(f"scrollX={res['scrollX']}")
    if res['docOverflowX'] != 'clip':
        problems.append(f"html overflow-x={res['docOverflowX']}")
    if res['bodyOverflowX'] != 'clip':
        problems.append(f"body overflow-x={res['bodyOverflowX']}")
    if res['bodyOverscrollX'] != 'none':
        problems.append(f"body overscroll-behavior-x={res['bodyOverscrollX']}")
    if res['overflowers']:
        problems.append('Überläufer: ' + ', '.join(res['overflowers']))
    for inp in res['inputs']:
        if inp['fontSize'] < 16:
            problems.append(f"{inp['tag']} font-size {inp['fontSize']}px < 16px")
    if res['smallTargets']:
        problems.append('Touch-Ziele <40px: ' + ', '.join(res['smallTargets']))
    if errors:
        problems.append('Konsolenfehler: ' + ' | '.join(errors[:3]))
    if bad_responses:
        problems.append('HTTP-Fehler: ' + ' | '.join(bad_responses[:3]))

    focus_ok = None
    if not mobile:
        page.evaluate("() => { document.body.focus?.(); }")
        page.keyboard.press('Tab')
        page.wait_for_timeout(120)
        focus = page.evaluate(
            """() => {
              const el = document.activeElement;
              if (!el || el === document.body) return { ok: false, tag: 'body' };
              const cs = getComputedStyle(el);
              return {
                ok: cs.outlineStyle !== 'none' && parseFloat(cs.outlineWidth) > 0,
                tag: el.tagName.toLowerCase(),
                outline: cs.outlineStyle + ' ' + cs.outlineWidth,
              };
            }"""
        )
        focus_ok = focus['ok']
        if not focus['ok']:
            problems.append(f"kein sichtbarer Tastatur-Fokus ({focus['tag']}, {focus.get('outline', '')})")

    result = {
        'width': width,
        'mode': 'mobile' if mobile else 'desktop',
        'ok': not problems,
        'problems': problems,
        'docH': page.evaluate('document.documentElement.scrollHeight'),
        'title': res['title'],
        'h1': res['h1'],
        **({'focus_visible': focus_ok} if focus_ok is not None else {}),
    }
    if shots and width in ((320, 390) if mobile else (1440,)):
        page.screenshot(path=str(shots / f'{shots_prefix}-{width}.png'), full_page=False)
    ctx.close()
    return result


def check_pwa(browser, url):
    ctx, page, errors, bad_responses = open_page(browser, url, 1280, 900, False)
    try:
        pwa = page.evaluate(PWA_JS)
    except Exception as exc:  # pragma: no cover
        pwa = {'ok': False, 'problems': [f'PWA-Check Fehler: {exc}'], 'sw': 'error'}
    problems = list(pwa.get('problems', []))
    if errors:
        problems.extend(errors[:2])
    if bad_responses:
        problems.extend(bad_responses[:2])
    ctx.close()
    return {
        'ok': not problems,
        'problems': problems,
        'sw': pwa.get('sw', ''),
        'manifest': pwa.get('manifestName', ''),
        'icons': pwa.get('iconCount', 0),
    }


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument('url', nargs='?', default='http://127.0.0.1:8080/')
    ap.add_argument('--screens', default='')
    args = ap.parse_args()
    shots = Path(args.screens) if args.screens else None
    if shots:
        shots.mkdir(parents=True, exist_ok=True)

    mobile_ok = True
    desktop_ok = True
    pwa_ok = True
    with sync_playwright() as p:
        browser = p.chromium.launch()
        for width in MOBILE_WIDTHS:
            result = check_view(browser, args.url, width, True, shots, 'mobile')
            mobile_ok = mobile_ok and result['ok']
            print(json.dumps(result, ensure_ascii=False))
        for width in DESKTOP_WIDTHS:
            result = check_view(browser, args.url, width, False, shots, 'desktop')
            desktop_ok = desktop_ok and result['ok']
            print(json.dumps(result, ensure_ascii=False))
        pwa = check_pwa(browser, args.url)
        pwa_ok = pwa['ok']
        print(json.dumps({'pwa': pwa}, ensure_ascii=False))
        browser.close()
    print('MOBILE_ALL_OK=' + ('true' if mobile_ok else 'false'))
    print('DESKTOP_ALL_OK=' + ('true' if desktop_ok else 'false'))
    print('PWA_ALL_OK=' + ('true' if pwa_ok else 'false'))
    return 0 if (mobile_ok and desktop_ok and pwa_ok) else 1


if __name__ == '__main__':
    sys.exit(main())
