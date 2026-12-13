#!/usr/bin/env python3
"""Fixture for the 8-bit asset path: writes art, manifest, main.sig and the expected screen.

    fixture8.py OUTDIR

A 64x64 8-bit background (mirrored copies of an asymmetric pattern, so tile flips
matter) loaded at a non-zero tile base, and a 16x16 256-colour sprite. The screen
the ROM must show is written to OUTDIR/expected.png (GBA 15-bit colours expanded
the way the emulator does).
"""
import os
import sys

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(here, "..", "..", "..", "tools", "gba"))
from pack import testkit as tk      # noqa: E402
from pack.png import encode_rgba    # noqa: E402


def c555(r, g, b):
    return ((r * 31 + 127) // 255, (g * 31 + 127) // 255, (b * 31 + 127) // 255)


def bg_pixel(x, y):
    # an asymmetric 8x8 motif (a gradient with a mark in one corner), mirrored by quadrant
    tx, ty = (x % 8), (y % 8)
    qx, qy = (x // 8) % 2, (y // 8) % 2
    if qx:
        tx = 7 - tx
    if qy:
        ty = 7 - ty
    n = ((x // 16) + (y // 16)) % 3                # three block colours
    r = 20 + n * 60
    g = 30 + tx * 24
    b = 30 + ty * 24
    if tx < 2 and ty < 2:
        r, g, b = 255, 255 - n * 60, 0
    return (r % 256, g % 256, b % 256)


def sprite_pixel(x, y):
    if (x - 7.5) ** 2 + (y - 7.5) ** 2 > 56:
        return None
    return (100 + x * 9, 60 + y * 9, 200 - x * 5)


def main(out):
    os.makedirs(os.path.join(out, "art"), exist_ok=True)
    tk.write_png(os.path.join(out, "art", "bg8.png"), 64, 64, bg_pixel)
    tk.write_png(os.path.join(out, "art", "spr8.png"), 16, 16, sprite_pixel)
    with open(os.path.join(out, "assets.toml"), "w") as f:
        f.write('[pack]\nname = "assets"\n\n'
                '[[reserve]]\nregion = "bg_vram"\nstart = 0\nsize = 1024\n\n'
                '[[background]]\nname = "bg8"\nsource = "art/bg8.png"\nbpp = 8\n\n'
                '[[sprite]]\nname = "spr8"\nsource = "art/spr8.png"\nbpp = 8\n')
    with open(os.path.join(out, "main.sig"), "w") as f:
        f.write("""use[gba::video];
use[gba::tile];
use[gba::sprite];
use[assets];

func main[] {
    video::mode0[1];
    video::objects[true];
    assets::load_all[];
    assets::bg8_show[0, 0];
    sprite::hide_all[];
    assets::spr8_place[0, 100, 60, 0];
    limit[1 == 1] {
        video::wait_vblank[];
    };
}
""")
    px = [(0, 0, 0)] * (240 * 160)
    for y in range(64):
        for x in range(64):
            px[y * 240 + x] = bg_pixel(x, y)
    for y in range(16):
        for x in range(16):
            p = sprite_pixel(x, y)
            if p:
                px[(60 + y) * 240 + 100 + x] = p

    def expand(p):                                 # what the emulator shows for a 5-bit channel
        r, g, b = c555(*p)
        return ((r << 3) | (r >> 2), (g << 3) | (g >> 2), (b << 3) | (b >> 2))
    rgba = bytearray()
    for p in px:
        rgba += bytes(expand(p)) + b"\xff"
    with open(os.path.join(out, "expected.png"), "wb") as f:
        f.write(encode_rgba(240, 160, bytes(rgba)))


if __name__ == "__main__":
    main(sys.argv[1])
