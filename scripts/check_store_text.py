"""Check the App Store text in store/app-store.md against Apple's limits.

Usage: python3 scripts/check_store_text.py
A heading ending in "[N]" limits the ```text block under it to N characters;
the product table's names and descriptions are limited to 30 and 45.
"""
import pathlib
import re
import sys

doc = pathlib.Path(__file__).resolve().parent.parent / "store" / "app-store.md"
text = doc.read_text(encoding="utf-8")
failed = False

for m in re.finditer(r"^#{2,3} ([^\n]+?) \[(\d+)\]\n+```text\n(.*?)\n```", text, re.S | re.M):
    title, limit, body = m.group(1), int(m.group(2)), m.group(3)
    n = len(body)
    ok = n <= limit
    failed |= not ok
    print(f"{'ok ' if ok else 'TOO LONG'} {n:>4}/{limit:<4} {title}")
    if "keyword" in title.lower() or "mots-cl" in title.lower():
        words = [w.strip() for w in body.split(",")]
        if any(w != w.strip() or not w for w in body.split(",")):
            print("   keywords: no spaces around commas, no empty entries")
            failed = True
        if len(set(w.lower() for w in words)) != len(words):
            print("   keywords: duplicates")
            failed = True

for row in re.findall(r"^\| `([^`]+)` \| (.+?) \| (.+?) \| (.+?) \| (.+?) \|$", text, re.M):
    product, *cells = row
    for cell, limit in zip(cells, (30, 45, 30, 45)):
        ok = len(cell) <= limit
        failed |= not ok
        print(f"{'ok ' if ok else 'TOO LONG'} {len(cell):>4}/{limit:<4} {product}: {cell}")

sys.exit(1 if failed else 0)
