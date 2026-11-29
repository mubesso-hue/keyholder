#!/usr/bin/env python3
"""Draws the app icon: a pixel yellow key on the night sky.

A 32 x 32 grid scaled up with hard edges. Writes the 1024 px icon for the app
and the small ones for the site. Run from the repository root:

    python3 scripts/make_icon.py
"""
from pathlib import Path
from PIL import Image

GRID = 32

NIGHT = (0x22, 0x26, 0x3F)      # Theme.night
HORIZON = (0x2A, 0x2F, 0x50)    # between night and Theme.panel
PANEL = (0x2E, 0x34, 0x59)      # Theme.panel
STAR = (0xE9, 0xE4, 0xF7)
DIM_STAR = (0x7F, 0x89, 0xB3)
OUTLINE = (0x15, 0x18, 0x2C)
# The key the bear holds.
GOLD = (0xFF, 0xD8, 0x4D)
LIGHT = (0xFF, 0xF6, 0xC2)
SHADE = (0xE8, 0xA9, 0x2A)

BOW = (8.5, 22.5)       # centre of the ring
BOW_OUTER = 6.2
BOW_INNER = 2.0


def is_key(x: int, y: int) -> bool:
    """The key lies on the diagonal, ring lower left, teeth upper right."""
    if not (0 <= x < GRID and 0 <= y < GRID):
        return False
    dx, dy = x - BOW[0], y - BOW[1]
    r2 = dx * dx + dy * dy
    if r2 <= BOW_OUTER ** 2:
        return r2 > BOW_INNER ** 2
    along = x - y                # grows towards the tip
    across = x + y - 31          # 0 on the key's axis, + is lower right
    if abs(across) <= 2 and -4 <= along <= 18:
        return True
    # Two teeth on the lower-right side of the shaft.
    return 3 <= across <= 6 and (8 <= along <= 11 or 15 <= along <= 18)


STARS = [  # (x, y, kind): '+' is the 3 x 3 plus, '.' a single pixel
    (6, 6, "+"), (25, 23, "+"),
    (15, 3, "."), (3, 12, "."), (28, 16, "."), (20, 29, "."), (19, 20, "."), (27, 4, "."),
]


def draw() -> Image.Image:
    img = Image.new("RGB", (GRID, GRID), NIGHT)
    px = img.load()
    for y in range(GRID):
        for x in range(GRID):
            if y >= 28:
                px[x, y] = PANEL
            elif y >= 25:
                px[x, y] = HORIZON
    for x, y, kind in STARS:
        if kind == "+":
            for ox, oy in ((0, 0), (1, 0), (-1, 0), (0, 1), (0, -1)):
                px[x + ox, y + oy] = STAR
        else:
            px[x, y] = DIM_STAR
    for y in range(GRID):
        for x in range(GRID):
            if is_key(x, y):
                if not is_key(x, y - 1):
                    px[x, y] = LIGHT
                elif not is_key(x, y + 1) or not is_key(x + 1, y):
                    px[x, y] = SHADE
                else:
                    px[x, y] = GOLD
            elif any(is_key(x + ox, y + oy) for ox in (-1, 0, 1) for oy in (-1, 0, 1)):
                px[x, y] = OUTLINE
    return img


def main() -> None:
    root = Path(__file__).resolve().parent.parent
    art = draw()
    outputs = {
        root / "ios/Keyholder/Resources/Backgrounds.xcassets/AppIcon.appiconset/icon-1024.png": 1024,
        root / "site/icon-180.png": 180,
        root / "site/favicon.png": 64,
    }
    big = art.resize((1024, 1024), Image.NEAREST)
    for path, size in outputs.items():
        out = big if size == 1024 else big.resize((size, size), Image.LANCZOS)
        assert out.mode == "RGB" and out.size == (size, size)   # no alpha: Apple refuses it
        out.save(path, optimize=True)
        print(path.relative_to(root), out.size)


if __name__ == "__main__":
    main()
