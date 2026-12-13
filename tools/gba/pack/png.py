"""A small PNG decoder (all colour types and bit depths, interlaced or not)."""
import struct
import zlib

from .image import Image, PackError

_SIG = b"\x89PNG\r\n\x1a\n"
_CHANNELS = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}


def _unfilter(data, pos, rows, rowbytes, bpp):
    """Undo PNG scanline filters; returns (list of row bytearrays, new pos)."""
    out = []
    prev = bytearray(rowbytes)
    for _ in range(rows):
        ft = data[pos]
        line = bytearray(data[pos + 1:pos + 1 + rowbytes])
        pos += 1 + rowbytes
        if ft == 1:
            for i in range(bpp, rowbytes):
                line[i] = (line[i] + line[i - bpp]) & 255
        elif ft == 2:
            for i in range(rowbytes):
                line[i] = (line[i] + prev[i]) & 255
        elif ft == 3:
            for i in range(rowbytes):
                left = line[i - bpp] if i >= bpp else 0
                line[i] = (line[i] + ((left + prev[i]) >> 1)) & 255
        elif ft == 4:
            for i in range(rowbytes):
                a = line[i - bpp] if i >= bpp else 0
                b = prev[i]
                c = prev[i - bpp] if i >= bpp else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pred = a if pa <= pb and pa <= pc else (b if pb <= pc else c)
                line[i] = (line[i] + pred) & 255
        elif ft != 0:
            raise PackError("PNG: bad filter type %d" % ft)
        out.append(line)
        prev = line
    return out, pos


def _samples(line, width, channels, depth):
    """Unpack one scanline into a flat list of integer samples."""
    n = width * channels
    if depth == 8:
        return list(line[:n])
    if depth == 16:
        return [(line[2 * i] << 8) | line[2 * i + 1] for i in range(n)]
    per = 8 // depth
    mask = (1 << depth) - 1
    out = []
    for i in range(n):
        out.append((line[i // per] >> (8 - depth * (i % per + 1))) & mask)
    return out


def decode(data, name="<png>"):
    if data[:8] != _SIG:
        raise PackError("%s: not a PNG file" % name)
    pos = 8
    ihdr = None
    plte = None
    trns = None
    idat = bytearray()
    while pos + 8 <= len(data):
        ln, typ = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + ln]
        pos += 12 + ln
        if typ == b"IHDR":
            ihdr = struct.unpack(">IIBBBBB", body)
        elif typ == b"PLTE":
            plte = body
        elif typ == b"tRNS":
            trns = body
        elif typ == b"IDAT":
            idat += body
        elif typ == b"IEND":
            break
    if ihdr is None:
        raise PackError("%s: missing IHDR" % name)
    w, h, depth, ctype, _comp, _filt, interlace = ihdr
    if ctype not in _CHANNELS:
        raise PackError("%s: bad PNG colour type %d" % (name, ctype))
    if ctype == 3 and plte is None:
        raise PackError("%s: indexed PNG without a palette" % name)
    channels = _CHANNELS[ctype]
    bits = channels * depth
    bpp = max(1, bits // 8)
    raw = zlib.decompress(bytes(idat))

    passes = [(0, 0, 1, 1)]
    if interlace:
        passes = [(0, 0, 8, 8), (4, 0, 8, 8), (0, 4, 4, 8), (2, 0, 4, 4),
                  (0, 2, 2, 4), (1, 0, 2, 2), (0, 1, 1, 2)]
    full = [[None] * w for _ in range(h)]   # per pixel: tuple of samples
    pos = 0
    for (x0, y0, dx, dy) in passes:
        pw = (w - x0 + dx - 1) // dx
        ph = (h - y0 + dy - 1) // dy
        if pw <= 0 or ph <= 0:
            continue
        rowbytes = (pw * bits + 7) // 8
        rows, pos = _unfilter(raw, pos, ph, rowbytes, bpp)
        for ry in range(ph):
            s = _samples(rows[ry], pw, channels, depth)
            for rx in range(pw):
                full[y0 + ry * dy][x0 + rx * dx] = tuple(s[rx * channels:(rx + 1) * channels])

    maxv = (1 << depth) - 1
    rgba = bytearray(w * h * 4)
    trans_key = None
    if trns is not None and ctype == 0 and len(trns) >= 2:
        trans_key = (struct.unpack(">H", trns[:2])[0],)
    elif trns is not None and ctype == 2 and len(trns) >= 6:
        trans_key = struct.unpack(">HHH", trns[:6])

    def scale(v):
        return v * 255 // maxv

    for y in range(h):
        for x in range(w):
            p = full[y][x]
            if ctype == 0:
                g = scale(p[0]); r = b = g; a = 255
            elif ctype == 2:
                r, g, b = scale(p[0]), scale(p[1]), scale(p[2]); a = 255
            elif ctype == 3:
                i = p[0]
                if i * 3 + 2 >= len(plte):
                    raise PackError("%s: palette index out of range" % name)
                r, g, b = plte[i * 3], plte[i * 3 + 1], plte[i * 3 + 2]
                a = trns[i] if trns is not None and i < len(trns) else 255
            elif ctype == 4:
                g = scale(p[0]); r = b = g; a = scale(p[1])
            else:
                r, g, b, a = scale(p[0]), scale(p[1]), scale(p[2]), scale(p[3])
            if trans_key is not None and p == trans_key:
                a = 0
            o = (y * w + x) * 4
            rgba[o:o + 4] = bytes((r, g, b, a))
    return Image.from_rgba(w, h, rgba)


def load(path):
    try:
        with open(path, "rb") as f:
            return decode(f.read(), path)
    except OSError as e:
        raise PackError("cannot read %s: %s" % (path, e))
    except zlib.error as e:
        raise PackError("%s: corrupt PNG data (%s)" % (path, e))


def encode_rgba(w, h, rgba):
    """Write a PNG (used by tests and the example art generator)."""
    raw = bytearray()
    for y in range(h):
        raw.append(0)
        raw += rgba[y * w * 4:(y + 1) * w * 4]

    def chunk(t, b):
        c = struct.pack(">I", len(b)) + t + b
        return c + struct.pack(">I", zlib.crc32(t + b) & 0xFFFFFFFF)

    return (_SIG + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b""))
