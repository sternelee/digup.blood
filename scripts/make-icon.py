#!/usr/bin/env python3
"""Draws the DigUp app icon (pixel blood drop on Blood's warm near-black ground) as an .icns.

Usage: scripts/make-icon.py <out.icns>
"""
import os
import shutil
import subprocess
import sys
import tempfile

from PIL import Image, ImageChops, ImageDraw, ImageFilter

SIZE = 1024
INSET = 100  # macOS icon grid: 824x824 rounded square centered on 1024
RADIUS = 185

GROUND = (10, 10, 10)
SURFACE = (19, 18, 17)
RULE = (42, 18, 22)
DEEP = (74, 12, 22)
RED = (220, 31, 58)
HOT = (255, 66, 88)
WET = (255, 138, 152)
DEEPEST = (143, 18, 38)

# 11x11 pixel blood drop: '#' red, 'H' wet highlight, 'd' deep shadow, '.' empty.
DROP = [
    ".....#.....",
    "....###....",
    "....###....",
    "...#####...",
    "...#HH##...",
    "..##HH###..",
    "..#######..",
    ".#########.",
    ".#########.",
    "..##ddd##..",
    "...#####...",
]


def rounded_mask(size, inset, radius):
    mask = Image.new("L", (size, size), 0)
    d = ImageDraw.Draw(mask)
    d.rounded_rectangle((inset, inset, size - inset, size - inset), radius=radius, fill=255)
    return mask


def draw_icon() -> Image.Image:
    img = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))

    # Soft crimson glow behind the drop.
    glow = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse((260, 240, 764, 760), fill=(220, 31, 58, 110))
    glow = glow.filter(ImageFilter.GaussianBlur(90))
    img.alpha_composite(glow)

    # Rounded-square plate.
    plate = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    pd = ImageDraw.Draw(plate)
    pd.rounded_rectangle((INSET, INSET, SIZE - INSET, SIZE - INSET), radius=RADIUS, fill=GROUND + (255,))
    # Faint top sheen fading into the ground.
    sheen = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    sd = ImageDraw.Draw(sheen)
    sheen_top = INSET + 4
    sheen_bottom = 600
    for y in range(sheen_top, sheen_bottom):
        a = int(52 * (1.0 - (y - sheen_top) / (sheen_bottom - sheen_top)))
        sd.line((INSET + 4, y, SIZE - INSET - 4, y), fill=SURFACE + (a,))
    sheen.putalpha(ImageChops.multiply(sheen.getchannel("A"), rounded_mask(SIZE, INSET + 4, RADIUS - 4)))
    plate = Image.alpha_composite(plate, sheen)
    # Crimson rim.
    pd = ImageDraw.Draw(plate)
    pd.rounded_rectangle((INSET, INSET, SIZE - INSET, SIZE - INSET), radius=RADIUS, outline=RULE + (255,), width=6)
    img.alpha_composite(plate)

    # Pixel blood drop.
    cell = 52
    grid = len(DROP)
    drop_w = grid * cell
    ox = (SIZE - drop_w) // 2
    oy = (SIZE - drop_w) // 2 - 34
    d = ImageDraw.Draw(img)
    for ry, row in enumerate(DROP):
        for cx, ch in enumerate(row):
            if ch == ".":
                continue
            color = {
                "#": RED,
                "H": WET,
                "d": DEEPEST,
            }[ch]
            x0 = ox + cx * cell
            y0 = oy + ry * cell
            d.rectangle((x0, y0, x0 + cell - 2, y0 + cell - 2), fill=color + (255,))

    # Pixel "flow" vein under the drop, fading at the ends.
    y = oy + drop_w + 22
    cells = 26
    cell_w = 22
    gap = 4
    total = cells * cell_w + (cells - 1) * gap
    fx = (SIZE - total) // 2
    for i in range(cells):
        # brightness pulses in the middle
        t = i / (cells - 1)
        strength = 1.0 - abs(t - 0.5) * 2.0
        if strength > 0.62:
            c = HOT
        elif strength > 0.3:
            c = RED
        else:
            c = DEEP
        x0 = fx + i * (cell_w + gap)
        d.rectangle((x0, y, x0 + cell_w - 2, y + 12), fill=c + (255,))

    # Mask the plate to the rounded square (keep glow inside too).
    mask = rounded_mask(SIZE, INSET, RADIUS)
    out = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    out.paste(img, (0, 0), mask)
    return out


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: make-icon.py <out.icns>", file=sys.stderr)
        return 2
    out_path = sys.argv[1]
    icon = draw_icon()
    tmp = tempfile.mkdtemp(prefix="digup-icon-")
    try:
        iconset = os.path.join(tmp, "AppIcon.iconset")
        os.makedirs(iconset)
        sizes = [
            (16, "icon_16x16.png"),
            (32, "icon_16x16@2x.png"),
            (32, "icon_32x32.png"),
            (64, "icon_32x32@2x.png"),
            (128, "icon_128x128.png"),
            (256, "icon_128x128@2x.png"),
            (256, "icon_256x256.png"),
            (512, "icon_256x256@2x.png"),
            (512, "icon_512x512.png"),
            (1024, "icon_512x512@2x.png"),
        ]
        for px, name in sizes:
            icon.resize((px, px), Image.LANCZOS).save(os.path.join(iconset, name))
        subprocess.run(["iconutil", "-c", "icns", iconset, "-o", out_path], check=True)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print(out_path)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
