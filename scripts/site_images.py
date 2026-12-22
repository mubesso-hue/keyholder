#!/usr/bin/env python3
"""Makes the website's phone screens from the store captures.

Reads store/screenshots/raw/<lang>/*.png (scripts/store_screenshots.sh) and
writes site/img/<lang>/:
  <screen>.webp       the whole screen, 720 px wide, for the phone frames
  <part>.webp         one part of a screen, brought forward on the page

The parts are cut where store/design/carousel.html cuts them (same CROPS), so
the site and the App Store screenshots show the same things. Run it again
after new captures:  python3 scripts/site_images.py
"""
from pathlib import Path
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
RAW = ROOT / "store" / "screenshots" / "raw"
OUT = ROOT / "site" / "img"

SCREENS = ["1-home", "2-decide", "3-focus", "6-request"]
SCREEN_WIDTH = 720

# x, y, width, height in the 1320 x 2868 capture. French wraps differently on
# the focus screen, so its rows sit lower.
CROPS = {
    "en": {"homeCard": ("1-home", 72, 982, 1176, 355), "morning": ("3-focus", 60, 1006, 1200, 207),
           "custom": ("3-focus", 60, 2121, 1200, 219)},
    "fr": {"homeCard": ("1-home", 72, 982, 1176, 355), "morning": ("3-focus", 60, 1123, 1200, 207),
           "custom": ("3-focus", 60, 2238, 1200, 219)},
}
PART_SCALE = 0.8   # parts show at most ~460 px wide, so this is enough for 2x screens


def save(image, path):
    path.parent.mkdir(parents=True, exist_ok=True)
    image.save(path, "WEBP", quality=84, method=6)
    print(f"{path.relative_to(ROOT)}  {image.width}x{image.height}  {path.stat().st_size // 1024} KB")


for lang, crops in CROPS.items():
    for name in SCREENS:
        shot = Image.open(RAW / lang / f"{name}.png").convert("RGB")
        height = round(shot.height * SCREEN_WIDTH / shot.width)
        save(shot.resize((SCREEN_WIDTH, height), Image.LANCZOS), OUT / lang / f"{name}.webp")
    for part, (name, x, y, w, h) in crops.items():
        shot = Image.open(RAW / lang / f"{name}.png").convert("RGB")
        piece = shot.crop((x, y, x + w, y + h))
        save(piece.resize((round(w * PART_SCALE), round(h * PART_SCALE)), Image.LANCZOS), OUT / lang / f"{part}.webp")
