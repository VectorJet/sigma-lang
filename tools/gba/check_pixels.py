#!/usr/bin/env python3
"""Check GBA screen pixels in a tools/gba/screenshot.sh picture (3x scale).

    check_pixels.py shot.png "x,y=r,g,b" ...      GBA coordinates (0..239, 0..159)

A pixel passes when each channel is within 16 of the expected value; the
sample is taken at the centre of the pixel's 3x3 block. Exits 1 on a mismatch.
"""
import sys
from PIL import Image

im = Image.open(sys.argv[1]).convert("RGB")
bad = 0
for spec in sys.argv[2:]:
    pos, want = spec.split("=")
    x, y = (int(v) for v in pos.split(","))
    want = tuple(int(v) for v in want.split(","))
    got = im.getpixel((x * 3 + 1, y * 3 + 1))
    if any(abs(a - b) > 16 for a, b in zip(got, want)):
        print("FAIL: (%d,%d) is %s, want %s" % (x, y, got, want))
        bad = 1
sys.exit(bad)
