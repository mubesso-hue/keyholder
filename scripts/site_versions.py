#!/usr/bin/env python3
"""Tag the site's scripts and styles with a version taken from their content.

keyholderlock.com sends its pages with max-age=0, so a browser always gets the
latest HTML, but Cloudflare lets browsers keep .js and .css files for 4 hours.
A changed script would then go unseen for hours. Every page therefore links
them as /scene.js?v=<hash of the file>: when a file changes, so does its link,
and the browser fetches the new one with the page.

Run it after changing any .js or .css file in site/, before committing:

    python3 scripts/site_versions.py          # rewrite the links
    python3 scripts/site_versions.py --check  # only say whether any link is stale
"""
import hashlib
import pathlib
import re
import sys

SITE = pathlib.Path(__file__).resolve().parent.parent / "site"
LINK = re.compile(r'(?P<attr>src|href)="/(?P<path>[^"?#]+\.(?:js|css))(?:\?v=[0-9a-f]+)?"')


def version(path: str) -> str:
    return hashlib.sha256((SITE / path).read_bytes()).hexdigest()[:10]


def main() -> int:
    check = "--check" in sys.argv[1:]
    stale = []
    for page in sorted(SITE.rglob("*.html")):
        text = page.read_text(encoding="utf-8")

        def tag(m: re.Match) -> str:
            path = m.group("path")
            if not (SITE / path).is_file():
                return m.group(0)
            return f'{m.group("attr")}="/{path}?v={version(path)}"'

        new = LINK.sub(tag, text)
        if new != text:
            stale.append(page.relative_to(SITE))
            if not check:
                page.write_text(new, encoding="utf-8")
    if check and stale:
        print("stale version links in:", ", ".join(map(str, stale)))
        return 1
    print(("updated: " + ", ".join(map(str, stale))) if stale else "all version links up to date")
    return 0


if __name__ == "__main__":
    sys.exit(main())
