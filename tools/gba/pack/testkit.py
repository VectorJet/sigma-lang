"""Writers for the formats gba-pack reads: used by the tests and the example's art generator."""
import json
import math
import struct
import wave
import zlib

from .png import encode_rgba


def rgba_image(w, h, pixels):
    """pixels: function (x, y) -> (r, g, b, a) or None for transparent."""
    buf = bytearray()
    for y in range(h):
        for x in range(w):
            p = pixels(x, y)
            buf += bytes(p if p is not None else (0, 0, 0, 0))
            if p is not None and len(p) == 3:
                buf += b"\xff"
    return buf


def write_png(path, w, h, pixels):
    with open(path, "wb") as f:
        f.write(encode_rgba(w, h, bytes(rgba_image(w, h, pixels))))


def write_wav(path, rate, samples):
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, s)) * 32000)) for s in samples))


def sweep(rate, seconds, f0, f1):
    n = int(rate * seconds)
    out, phase = [], 0.0
    for i in range(n):
        t = i / n
        phase += 2 * math.pi * (f0 + (f1 - f0) * t) / rate
        out.append(math.sin(phase) * (1 - t))
    return out


def slice_chunk(name, x, y, w, h, pivot=None, center=None):
    """An Aseprite slice chunk (0x2022) with one key on frame 0."""
    flags = (1 if center else 0) | (2 if pivot else 0)
    body = struct.pack("<III", 1, flags, 0) + struct.pack("<H", len(name)) + name.encode()
    body += struct.pack("<Iiiii", 0, x, y, w, h)
    if center:
        body += struct.pack("<iiII", *center)
    if pivot:
        body += struct.pack("<ii", *pivot)
    return struct.pack("<IH", len(body) + 6, 0x2022) + body


def write_ase(path, w, h, frames, durations, tags=(), slices=()):
    """frames: list of pixel functions (x, y) -> (r, g, b, a)|None. tags: (name, from, to, dir)."""
    def chunk(t, body):
        return struct.pack("<IH", len(body) + 6, t) + body

    out = bytearray()
    for fi, fn in enumerate(frames):
        chunks = []
        if fi == 0:
            chunks.append(chunk(0x2004, struct.pack("<HHHHHHB", 3, 0, 0, 0, 0, 0, 255) + b"\0\0\0"
                                + struct.pack("<H", 5) + b"Layer"))
            if tags:
                body = struct.pack("<H", len(tags)) + bytes(8)
                for (name, a, b, d) in tags:
                    body += struct.pack("<HHBH", a, b, d, 0) + bytes(6) + bytes((0, 0, 0, 0))
                    body += struct.pack("<H", len(name)) + name.encode()
                chunks.append(chunk(0x2018, body))
        if fi == 0:
            for sl in slices:
                chunks.append(slice_chunk(*sl))
        raw = bytes(rgba_image(w, h, fn))
        cel = struct.pack("<HhhBHh", 0, 0, 0, 255, 2, 0) + bytes(5) + struct.pack("<HH", w, h) + zlib.compress(raw)
        chunks.append(chunk(0x2005, cel))
        body = b"".join(chunks)
        out += struct.pack("<IHHHHI", 16 + len(body), 0xF1FA, len(chunks), durations[fi], 0, len(chunks)) + body
    header = struct.pack("<IHHHHHI", 128 + len(out), 0xA5E0, len(frames), w, h, 32, 1)
    header += struct.pack("<HII", 100, 0, 0) + bytes((0,)) + bytes(3) + struct.pack("<H", 0) + bytes(2) + bytes(84)
    header = header.ljust(128, b"\0")
    with open(path, "wb") as f:
        f.write(header + out)


def write_tmj(path, w, h, tw, th, tileset, layers):
    """tileset: dict for an embedded tileset; layers: list of Tiled layer dicts."""
    d = {"type": "map", "version": "1.10", "orientation": "orthogonal", "renderorder": "right-down",
         "width": w, "height": h, "tilewidth": tw, "tileheight": th, "infinite": False,
         "tilesets": [tileset], "layers": layers}
    with open(path, "w") as f:
        json.dump(d, f, indent=1)


def write_ase_tileset_file(path, tw, th, tile_fns, tileset_id=0, empty0=True):
    """An Aseprite file that only holds a tileset (what another file's tilemap can point to)."""
    def chunk(t, body):
        return struct.pack("<IH", len(body) + 6, t) + body

    raw = b"".join(bytes(rgba_image(tw, th, f)) for f in tile_fns)
    name = struct.pack("<H", 5) + b"tiles"
    tset = (struct.pack("<IIIHHh", tileset_id, 2 | (4 if empty0 else 0), len(tile_fns), tw, th, 1) + bytes(14) + name
            + struct.pack("<I", len(zlib.compress(raw))) + zlib.compress(raw))
    body = chunk(0x2023, tset)
    frame = struct.pack("<IHHHHI", 16 + len(body), 0xF1FA, 1, 100, 0, 1) + body
    header = struct.pack("<IHHHHHI", 128 + len(frame), 0xA5E0, 1, tw, th, 32, 1)
    header += struct.pack("<HII", 100, 0, 0) + bytes(100)
    with open(path, "wb") as f:
        f.write(header.ljust(128, b"\0") + frame)


def write_ase_tilemap(path, tw, th, tile_fns, wt, ht, words, slices=(), empty0=True, external=None):
    """A one-frame Aseprite file with a tilemap layer: tile_fns are pixel functions of the
    tileset's tiles (tile 0 first), words are the wt*ht tile words (id | flip bits: x 1<<29,
    y 1<<30, diagonal 1<<31); slices: (name, x, y, w, h, pivot-or-None)."""
    def chunk(t, body):
        return struct.pack("<IH", len(body) + 6, t) + body

    def s(txt):
        return struct.pack("<H", len(txt)) + txt.encode()

    layer = struct.pack("<HHHHHHB", 3, 2, 0, 0, 0, 0, 255) + bytes(3) + s("Map") + struct.pack("<I", 0)
    if external:
        # the tiles live in the file `external` (its tileset 0); only a reference is stored here
        tset = (struct.pack("<IIIHHh", 0, 1 | (4 if empty0 else 0), len(tile_fns), tw, th, 1) + bytes(14) + s("tiles")
                + struct.pack("<II", 7, 0))
    else:
        raw = b"".join(bytes(rgba_image(tw, th, f)) for f in tile_fns)
        tset = (struct.pack("<IIIHHh", 0, 2 | (4 if empty0 else 0), len(tile_fns), tw, th, 1) + bytes(14) + s("tiles")
                + struct.pack("<I", len(zlib.compress(raw))) + zlib.compress(raw))
    data = b"".join(struct.pack("<I", w) for w in words)
    cel = (struct.pack("<HhhBHh", 0, 0, 0, 255, 3, 0) + bytes(5)
           + struct.pack("<HHHIIII", wt, ht, 32, 0x1FFFFFFF, 1 << 29, 1 << 30, 1 << 31) + bytes(10) + zlib.compress(data))
    chunks = [chunk(0x2004, layer)]
    if external:
        chunks.append(chunk(0x2008, struct.pack("<I", 1) + bytes(8) + struct.pack("<I", 7) + bytes((1,)) + bytes(7) + s(external)))
    chunks += [chunk(0x2023, tset), chunk(0x2005, cel)]
    for (name, x, y, w, h, pivot) in slices:
        body = struct.pack("<IIi", 1, 2 if pivot else 0, 0)[:12] + s(name)
        body += struct.pack("<Iiiii", 0, x, y, w, h)
        if pivot:
            body += struct.pack("<ii", *pivot)
        chunks.append(chunk(0x2022, body))
    body = b"".join(chunks)
    frame = struct.pack("<IHHHHI", 16 + len(body), 0xF1FA, len(chunks), 100, 0, len(chunks)) + body
    w, h = wt * tw, ht * th
    header = struct.pack("<IHHHHHI", 128 + len(frame), 0xA5E0, 1, w, h, 32, 1)
    header += struct.pack("<HII", 100, 0, 0) + bytes(100)
    with open(path, "wb") as f:
        f.write(header.ljust(128, b"\0") + frame)
