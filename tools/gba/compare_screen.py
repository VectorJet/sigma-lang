#!/usr/bin/env python3
"""Compare a tools/gba/screenshot.sh picture (3x scale) with an expected 240x160 PNG.

    compare_screen.py shot.png expected.png [tolerance] [max_bad]

Every GBA pixel is sampled at the centre of its 3x3 block; a pixel is bad when a
channel differs by more than `tolerance` (default 12). Exits 1 if more than
`max_bad` (default 0) pixels are bad.
"""
import sys
from PIL import Image

shot = Image.open(sys.argv[1]).convert("RGB")
want = Image.open(sys.argv[2]).convert("RGB")
tol = int(sys.argv[3]) if len(sys.argv) > 3 else 12
max_bad = int(sys.argv[4]) if len(sys.argv) > 4 else 0
bad = 0
for y in range(160):
    for x in range(240):
        a = shot.getpixel((x * 3 + 1, y * 3 + 1))
        b = want.getpixel((x, y))
        if any(abs(p - q) > tol for p, q in zip(a, b)):
            if bad < 5:
                print("FAIL: (%d,%d) shows %s, want %s" % (x, y, a, b))
            bad += 1
print("%d of %d pixels differ" % (bad, 240 * 160))
sys.exit(1 if bad > max_bad else 0)
