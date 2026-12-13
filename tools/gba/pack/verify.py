"""Check an emulator memory dump against the source art.

tools/gba/dump_mem.sh writes vram.bin / pal.bin / oam.bin / io.bin / ewram.bin; this
renders what the GBA's video hardware would show from them and compares it with the
pictures the assets were made from. It is an independent re-implementation of the
tile/palette/flip rules, so it catches packer and loader bugs alike.
"""
import os
import struct

from . import aseprite, png, tiled
from .image import Image, PackError, rgb555


class Hw:
    def __init__(self, d):
        rd = lambda n: open(os.path.join(d, n), "rb").read()
        self.vram, self.pal, self.oam, self.io, self.ewram = (
            rd("vram.bin"), rd("pal.bin"), rd("oam.bin"), rd("io.bin"), rd("ewram.bin"))

    def u16(self, buf, off):
        return struct.unpack_from("<H", buf, off)[0]

    def colour(self, idx, obj=False):
        return self.u16(self.pal, (256 if obj else 0) * 2 + idx * 2)

    def bg(self, n):
        """-> Image of the whole background plane (-1 where colour index 0)."""
        cnt = self.u16(self.io, 8 + 2 * n)
        return self.plane((cnt >> 2) & 3, (cnt >> 7) & 1, (cnt >> 8) & 31, cnt >> 14)

    def plane(self, cb, bpp8, sb, size):
        """A text background plane from explicit character block, depth, screen block and size code."""
        tw, th = (32 if size in (0, 2) else 64), (32 if size in (0, 1) else 64)
        img = Image(tw * 8, th * 8)
        for ty in range(th):
            for tx in range(tw):
                blk = (tx // 32) + (ty // 32) * (tw // 32)
                e = self.u16(self.vram, (sb + blk) * 2048 + ((ty % 32) * 32 + tx % 32) * 2)
                tile, hf, vf, bank = e & 1023, (e >> 10) & 1, (e >> 11) & 1, e >> 12
                base = cb * 16384 + tile * (64 if bpp8 else 32)
                for y in range(8):
                    for x in range(8):
                        sx, sy = (7 - x if hf else x), (7 - y if vf else y)
                        if bpp8:
                            ci = self.vram[base + sy * 8 + sx]
                            col = self.colour(ci) if ci else -1
                        else:
                            b = self.vram[base + sy * 4 + sx // 2]
                            ci = (b >> 4) if sx & 1 else (b & 15)
                            col = self.colour(bank * 16 + ci) if ci else -1
                        img.px[(ty * 8 + y) * img.w + tx * 8 + x] = col
        return img

    def sprite(self, n):
        """-> Image of OAM entry n (1D mapping)."""
        a0, a1, a2 = (self.u16(self.oam, n * 8 + k) for k in (0, 2, 4))
        shape, size = a0 >> 14, a1 >> 14
        dims = {(0, 0): (8, 8), (0, 1): (16, 16), (0, 2): (32, 32), (0, 3): (64, 64),
                (1, 0): (16, 8), (1, 1): (32, 8), (1, 2): (32, 16), (1, 3): (64, 32),
                (2, 0): (8, 16), (2, 1): (8, 32), (2, 2): (16, 32), (2, 3): (32, 64)}
        w, h = dims[(shape, size)]
        tile, bank, c256 = a2 & 1023, a2 >> 12, (a0 >> 13) & 1
        img = Image(w, h)
        step = 2 if c256 else 1
        for ty in range(h // 8):
            for tx in range(w // 8):
                t = tile + (ty * (w // 8) + tx) * step
                base = 0x10000 + t * 32
                for y in range(8):
                    for x in range(8):
                        if c256:
                            ci = self.vram[base + y * 8 + x]
                            col = self.colour(ci, True) if ci else -1
                        else:
                            b = self.vram[base + y * 4 + x // 2]
                            ci = (b >> 4) if x & 1 else (b & 15)
                            col = self.colour(bank * 16 + ci, True) if ci else -1
                        img.px[(ty * 8 + y) * w + tx * 8 + x] = col
        return img


def diff(got, want, what, limit=5):
    """Number of differing pixels between two same-size images; prints the first few."""
    bad = 0
    for i, (a, b) in enumerate(zip(got.px, want.px)):
        if a != b:
            if bad < limit:
                print("  %s: pixel (%d,%d) is %s, source has %s" % (what, i % got.w, i // got.w, a, b))
            bad += 1
    return bad


def layer_image(m, layer):
    return tiled.render_layer(m, layer)


def check_background(hw, bg, source, plane=None):
    if source.endswith((".ase", ".aseprite")):
        want = aseprite.load(source).frames[0]
    else:
        want = png.load(source)
    got = plane if plane is not None else hw.bg(bg)
    return diff(got.crop(0, 0, want.w, want.h), want, "bg%d vs %s" % (bg, os.path.basename(source)))


def check_sprite(hw, n, source, frame=0):
    spr = aseprite.load(source)
    want = spr.frames[frame]
    return diff(hw.sprite(n), want, "sprite %d vs %s frame %d" % (n, os.path.basename(source), frame))


def check_map(hw, tmj, layers, bgs, cam_x, cam_y, frames=None):
    """Compare each background's visible window with the source layer at the camera."""
    m = tiled.load(tmj)
    by = {l.name: l for l in m.layers}
    bad = 0
    for name, bg in zip(layers, bgs):
        plane = hw.bg(bg)
        src = tiled.render_layer(m, by[name], frames)
        # the scroll registers are write-only (the dump cannot see them), so the window is
        # taken where the game's camera puts it: scroll = camera modulo the plane size
        hofs, vofs = cam_x % plane.w, cam_y % plane.h
        view = Image(240, 160)
        want = Image(240, 160)
        for y in range(160):
            for x in range(240):
                view.px[y * 240 + x] = plane.px[((vofs + y) % plane.h) * plane.w + (hofs + x) % plane.w]
                sx, sy = cam_x + x, cam_y + y
                if sx < src.w and sy < src.h:
                    want.px[y * 240 + x] = src.px[sy * src.w + sx]
        bad += diff(view, want, "bg%d (%s)" % (bg, name))
    return bad
