"""Decoded images: 15-bit BGR colours, -1 for transparent.

A pixel is an int 0..32767 (r | g << 5 | b << 10, the GBA's native format) or
-1 when it is (mostly) transparent. Everything downstream works on these.
"""


class PackError(Exception):
    """A problem with an input file or manifest; reported without a traceback."""


def rgb555(r, g, b):
    return ((r * 31 + 127) // 255) | (((g * 31 + 127) // 255) << 5) | (((b * 31 + 127) // 255) << 10)


def split555(c):
    return c & 31, (c >> 5) & 31, (c >> 10) & 31


class Image:
    def __init__(self, w, h, px=None):
        self.w, self.h = w, h
        self.px = px if px is not None else [-1] * (w * h)

    @staticmethod
    def from_rgba(w, h, rgba, alpha_cut=128):
        """rgba: bytes/bytearray, 4 bytes per pixel."""
        px = [-1] * (w * h)
        for i in range(w * h):
            r, g, b, a = rgba[i * 4:i * 4 + 4]
            if a >= alpha_cut:
                px[i] = rgb555(r, g, b)
        return Image(w, h, px)

    def get(self, x, y):
        return self.px[y * self.w + x]

    def crop(self, x, y, w, h):
        out = Image(w, h)
        for yy in range(h):
            sy = y + yy
            if 0 <= sy < self.h:
                for xx in range(w):
                    sx = x + xx
                    if 0 <= sx < self.w:
                        out.px[yy * w + xx] = self.px[sy * self.w + sx]
        return out

    def blit(self, src, dx, dy):
        """Draw src over self at (dx, dy); transparent source pixels keep the destination."""
        for yy in range(src.h):
            ty = dy + yy
            if not 0 <= ty < self.h:
                continue
            for xx in range(src.w):
                tx = dx + xx
                if 0 <= tx < self.w:
                    c = src.px[yy * src.w + xx]
                    if c >= 0:
                        self.px[ty * self.w + tx] = c

    def transposed(self):
        out = Image(self.h, self.w)
        for y in range(self.h):
            for x in range(self.w):
                out.px[x * self.h + y] = self.px[y * self.w + x]
        return out

    def hflipped(self):
        out = Image(self.w, self.h)
        for y in range(self.h):
            row = self.px[y * self.w:(y + 1) * self.w]
            out.px[y * self.w:(y + 1) * self.w] = row[::-1]
        return out

    def vflipped(self):
        out = Image(self.w, self.h)
        for y in range(self.h):
            out.px[(self.h - 1 - y) * self.w:(self.h - y) * self.w] = self.px[y * self.w:(y + 1) * self.w]
        return out

    def is_blank(self):
        return all(c < 0 for c in self.px)

    def colours(self):
        counts = {}
        for c in self.px:
            if c >= 0:
                counts[c] = counts.get(c, 0) + 1
        return counts
