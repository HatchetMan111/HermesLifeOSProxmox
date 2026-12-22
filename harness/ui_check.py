#!/usr/bin/env python3
"""UI-/Mobile-Check für das Hermes-Life-OS-Dashboard (Playwright/Chromium).

Prüft über die Breiten 320–430 px (is_mobile, has_touch, DPR 3):
  - kein horizontales Scrollen / Verschieben der Seite
  - html/body: overflow-x clip, overscroll-behavior-x none
  - sichtbare input/select/textarea: font-size >= 16 px (kein iOS-Auto-Zoom)
  - keine Elemente, die seitlich über den Viewport ragen
    (gewollte overflow-x-Scroller sind ausgenommen)
  - interaktive Ziele (Buttons/Links) mindestens 40 px hoch
  - keine Konsolen-/Page-Fehler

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

WIDTHS = (320, 360, 375, 390, 414, 430)


def check_width(page, url: str, width: int) -> dict:
    page.set_viewport_size({"width": width, "height": 844})
    errors: list[str] = []
    page.on("console", lambda m: errors.append(m.text) if m.type == "error" else None)
    page.on("pageerror", lambda e: errors.append(str(e)))
    page.goto(url, wait_until="networkidle", timeout=30000)
    page.wait_for_timeout(450)

    res = page.evaluate(
        """() => {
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
    )

    problems = []
    if res["docScrollWidth"] > res["innerWidth"]:
        problems.append(f"document.scrollWidth {res['docScrollWidth']} > {res['innerWidth']}")
    if res["bodyScrollWidth"] > res["innerWidth"]:
        problems.append(f"body.scrollWidth {res['bodyScrollWidth']} > {res['innerWidth']}")
    if res["scrollX"] != 0:
        problems.append(f"scrollX={res['scrollX']}")
    if res["docOverflowX"] != "clip":
        problems.append(f"html overflow-x={res['docOverflowX']}")
    if res["bodyOverflowX"] != "clip":
        problems.append(f"body overflow-x={res['bodyOverflowX']}")
    if res["bodyOverscrollX"] != "none":
        problems.append(f"body overscroll-behavior-x={res['bodyOverscrollX']}")
    if res["overflowers"]:
        problems.append("Überläufer: " + ", ".join(res["overflowers"]))
    for inp in res["inputs"]:
        if inp["fontSize"] < 16:
            problems.append(f"{inp['tag']} font-size {inp['fontSize']}px < 16px")
    if res["smallTargets"]:
        problems.append("Touch-Ziele <40px: " + ", ".join(res["smallTargets"]))
    if errors:
        problems.append("Konsolenfehler: " + " | ".join(errors[:3]))

    return {
        "width": width,
        "ok": not problems,
        "problems": problems,
        "docH": page.evaluate("document.documentElement.scrollHeight"),
        "title": res["title"],
        "h1": res["h1"],
    }


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("url", nargs="?", default="http://127.0.0.1:8080/")
    ap.add_argument("--screens", default="")
    args = ap.parse_args()
    shots = Path(args.screens) if args.screens else None
    if shots:
        shots.mkdir(parents=True, exist_ok=True)

    all_ok = True
    with sync_playwright() as p:
        browser = p.chromium.launch()
        ctx = browser.new_context(
            viewport={"width": 390, "height": 844},
            is_mobile=True,
            has_touch=True,
            device_scale_factor=3,
            color_scheme="dark",
        )
        page = ctx.new_page()
        for width in WIDTHS:
            result = check_width(page, args.url, width)
            all_ok = all_ok and result["ok"]
            print(json.dumps(result, ensure_ascii=False))
            if shots and width in (320, 390):
                page.screenshot(path=str(shots / f"mobile-{width}.png"), full_page=False)
        ctx.close()
        browser.close()
    print("MOBILE_ALL_OK=" + ("true" if all_ok else "false"))
    return 0 if all_ok else 1


if __name__ == "__main__":
    sys.exit(main())
