#!/usr/bin/env python3
"""Sync shared mobile-web/index.html into iOS Scriptable and Android assets."""

from pathlib import Path
import json
import sys

ROOT = Path(__file__).resolve().parent.parent
SRC_HTML = ROOT / "mobile-web" / "index.html"
LAUNCHER_JS = ROOT / "ios-scriptable" / "launcher.js"
OUT_SCRIPTABLE_JS = ROOT / "ios-scriptable" / "Slovo.js"
OUT_ANDROID_HTML = ROOT / "android" / "app" / "src" / "main" / "assets" / "index.html"
PLACEHOLDER = '/*__MOBILE_HTML_JSON__*/ ""'


def build_outputs():
    html = SRC_HTML.read_text(encoding="utf-8")
    launcher = LAUNCHER_JS.read_text(encoding="utf-8")
    if PLACEHOLDER not in launcher:
        raise RuntimeError(f"Placeholder {PLACEHOLDER!r} not found in {LAUNCHER_JS.relative_to(ROOT)}")
    if "/*__SLOVO_BOOT__*/" not in html:
        raise RuntimeError(f"Boot marker /*__SLOVO_BOOT__*/ not found in {SRC_HTML.relative_to(ROOT)}")

    html_json = json.dumps(html, ensure_ascii=False)
    scriptable_js = launcher.replace(PLACEHOLDER, html_json, 1)
    return html, scriptable_js


def main():
    check_only = "--check" in sys.argv[1:]
    html, scriptable_js = build_outputs()

    if check_only:
        ok = True
        if not OUT_SCRIPTABLE_JS.exists() or OUT_SCRIPTABLE_JS.read_text(encoding="utf-8") != scriptable_js:
            print(f"OUT OF SYNC: {OUT_SCRIPTABLE_JS.relative_to(ROOT)}", file=sys.stderr)
            ok = False
        if not OUT_ANDROID_HTML.exists() or OUT_ANDROID_HTML.read_text(encoding="utf-8") != html:
            print(f"OUT OF SYNC: {OUT_ANDROID_HTML.relative_to(ROOT)}", file=sys.stderr)
            ok = False
        if ok:
            print("Mobile UI outputs are in sync.")
            return 0
        return 1

    OUT_SCRIPTABLE_JS.parent.mkdir(parents=True, exist_ok=True)
    OUT_ANDROID_HTML.parent.mkdir(parents=True, exist_ok=True)
    OUT_SCRIPTABLE_JS.write_text(scriptable_js, encoding="utf-8")
    OUT_ANDROID_HTML.write_text(html, encoding="utf-8")
    print(f"Synced:\n  - {OUT_SCRIPTABLE_JS.relative_to(ROOT)}\n  - {OUT_ANDROID_HTML.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
