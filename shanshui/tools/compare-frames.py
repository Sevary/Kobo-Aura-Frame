#!/usr/bin/env python3
"""Compares two grey frames (the C rasterizer's and the browser's) and writes a picture of both and their difference.

    python tools/compare-frames.py C.pgm BROWSER.pgm OUT.png

Prints the mean and maximum difference, and how many pixels differ by more than 8 and 32 grey levels.
Needs Pillow.
"""
import sys

from PIL import Image, ImageChops, ImageOps


def main():
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    a = Image.open(sys.argv[1]).convert("L")
    b = Image.open(sys.argv[2]).convert("L")
    d = ImageChops.difference(a, b)
    hist = d.histogram()
    n = a.width * a.height
    mean = sum(i * c for i, c in enumerate(hist)) / n
    over8 = sum(hist[9:]) / n * 100
    over32 = sum(hist[33:]) / n * 100
    print(f"mean |diff| {mean:.2f}, max {max(i for i, c in enumerate(hist) if c)}, "
          f">8: {over8:.2f} % of pixels, >32: {over32:.2f} %")
    # Mean grey of each, to spot a systematic lighter/darker rendering.
    ha, hb = a.histogram(), b.histogram()
    print(f"mean grey: C {sum(i * c for i, c in enumerate(ha)) / n:.1f}, "
          f"browser {sum(i * c for i, c in enumerate(hb)) / n:.1f}")
    out = Image.new("L", (a.width, a.height * 3), 255)
    out.paste(a, (0, 0))
    out.paste(b, (0, a.height))
    out.paste(ImageOps.invert(d.point(lambda v: min(255, v * 4))), (0, 2 * a.height))
    out.save(sys.argv[3])


if __name__ == "__main__":
    main()
