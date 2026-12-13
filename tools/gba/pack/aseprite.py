"""Aseprite (.ase / .aseprite) reader: composited frames, durations and tags.

Handles RGBA, grayscale and indexed colour depth, layers (visibility, opacity,
groups), raw / linked / zlib cels, the new palette chunk and tags. Blend modes
other than normal are drawn as normal.
"""
import os
import struct
import zlib

from .image import Image, PackError, rgb555

FORWARD, REVERSE, PINGPONG, PINGPONG_REVERSE = 0, 1, 2, 3


class Tag:
    def __init__(self, name, first, last, direction, repeat):
        self.name, self.first, self.last = name, first, last
        self.direction, self.repeat = direction, repeat


class Slice:
    """A named rectangle (hitbox, anchor ...). Keys change over frames; frame 0's is kept."""

    def __init__(self, name, x, y, w, h, center=None, pivot=None):
        self.name, self.x, self.y, self.w, self.h = name, x, y, w, h
        self.center, self.pivot = center, pivot      # 9-patch (x, y, w, h) / (x, y) or None


class Sprite:
    def __init__(self, w, h):
        self.w, self.h = w, h
        self.frames = []       # list of Image
        self.durations = []    # milliseconds per frame
        self.tags = []
        self.slices = []
        self.layer_names = []
        self.tilesets = {}


def _cel_pixels(depth, data, w, h, palette, trans_index):
    out = bytearray(w * h * 4)
    if depth == 32:
        out[:] = data[:w * h * 4]
    elif depth == 16:
        for i in range(w * h):
            v, a = data[i * 2], data[i * 2 + 1]
            out[i * 4:i * 4 + 4] = bytes((v, v, v, a))
    else:
        for i in range(w * h):
            idx = data[i]
            if idx == trans_index or idx >= len(palette):
                continue
            out[i * 4:i * 4 + 4] = bytes(palette[idx])
    return out


def _str(body, p):
    n = struct.unpack_from("<H", body, p)[0]
    return body[p + 2:p + 2 + n].decode("utf-8", "replace"), p + 2 + n


def _tileset_images(depth, body, palette, trans_index):
    """A tileset chunk: (id, tileset dict or {"external": (file id, tileset id)}).
    The dict holds w, h, empty0 and `tiles`, a list of RGBA bytearrays (tile w*h pixels)."""
    tid, flags, ntiles, tw, th = struct.unpack_from("<IIIHH", body, 0)
    p = 4 + 4 + 4 + 2 + 2 + 2 + 14
    _name, p = _str(body, p)
    ext = None
    if flags & 1:
        ext = struct.unpack_from("<II", body, p)
        p += 8
    if not flags & 2:
        if ext is None:
            raise PackError("tileset %d has no tiles" % tid)
        return tid, {"external": ext, "w": tw, "h": th, "empty0": bool(flags & 4), "tiles": None}
    n = struct.unpack_from("<I", body, p)[0]
    raw = zlib.decompress(body[p + 4:p + 4 + n])
    bpp = depth // 8
    out = []
    for i in range(ntiles):
        chunk = raw[i * tw * th * bpp:(i + 1) * tw * th * bpp]
        out.append(_cel_pixels(depth, chunk, tw, th, palette, trans_index))
    return tid, {"w": tw, "h": th, "empty0": bool(flags & 4), "tiles": out}


def _tilemap_pixels(cel, tileset):
    """Render a tilemap cel (list of tile words) to RGBA bytes of the cel's pixel size."""
    wt, ht, vals, masks = cel
    tw, th = tileset["w"], tileset["h"]
    out = bytearray(wt * tw * ht * th * 4)
    idm, xm, ym, dm = masks
    for ty in range(ht):
        for tx in range(wt):
            v = vals[ty * wt + tx]
            tid = v & idm
            if tid == 0 and tileset["empty0"]:
                continue
            if tid >= len(tileset["tiles"]):
                raise PackError("tilemap uses tile %d but the tileset has %d" % (tid, len(tileset["tiles"])))
            src = tileset["tiles"][tid]
            for y in range(th):
                for x in range(tw):
                    sx, sy = x, y
                    if v & dm:
                        sx, sy = sy, sx
                    if v & xm:
                        sx = tw - 1 - sx
                    if v & ym:
                        sy = th - 1 - sy
                    o = (sy * tw + sx) * 4
                    d = ((ty * th + y) * wt * tw + tx * tw + x) * 4
                    out[d:d + 4] = src[o:o + 4]
    return out


def load(path, only_layer=None):
    try:
        with open(path, "rb") as f:
            d = f.read()
    except OSError as e:
        raise PackError("cannot read %s: %s" % (path, e))
    if len(d) < 128 or struct.unpack_from("<H", d, 4)[0] != 0xA5E0:
        raise PackError("%s: not an Aseprite file" % path)
    nframes, w, h, depth = struct.unpack_from("<HHHH", d, 6)
    if depth not in (8, 16, 32):
        raise PackError("%s: unsupported colour depth %d" % (path, depth))
    trans_index = d[28]
    spr = Sprite(w, h)
    palette = []                 # list of (r, g, b, a)
    layers = []                  # (flags, type, opacity, child_level)
    layer_tileset = {}           # layer index -> tileset id (tilemap layers)
    tilesets = {}                # tileset id -> dict
    externals = {}               # external file id -> file name
    cels = []                    # per frame: list of (layer, x, y, opacity, rgba, cw, ch)
    cel_by = {}                  # (frame, layer) -> cel tuple, for linked cels
    pos = 128
    for fi in range(nframes):
        if pos + 16 > len(d):
            raise PackError("%s: truncated" % path)
        fsize, magic, old_n, dur, _r, new_n = struct.unpack_from("<IHHHHI", d, pos)
        if magic != 0xF1FA:
            raise PackError("%s: bad frame header" % path)
        nchunks = new_n if new_n else old_n
        spr.durations.append(dur or 100)
        fcels = []
        cp = pos + 16
        for _ in range(nchunks):
            csize, ctype = struct.unpack_from("<IH", d, cp)
            body = d[cp + 6:cp + csize]
            cp += csize
            if ctype == 0x2004:                       # layer
                flags, ltype, level = struct.unpack_from("<HHH", body, 0)
                opacity = body[12]
                lname, lp = _str(body, 16)
                if ltype == 2:
                    layer_tileset[len(layers)] = struct.unpack_from("<I", body, lp)[0]
                layers.append((flags, ltype, opacity, level))
                spr.layer_names.append(lname)
            elif ctype == 0x2019:                     # palette
                size, first, last = struct.unpack_from("<III", body, 0)
                if size > len(palette):
                    palette.extend([(0, 0, 0, 255)] * (size - len(palette)))
                p = 20
                for i in range(first, last + 1):
                    fl = struct.unpack_from("<H", body, p)[0]
                    r, g, b, a = body[p + 2:p + 6]
                    palette[i] = (r, g, b, a)
                    p += 6
                    if fl & 1:
                        n = struct.unpack_from("<H", body, p)[0]
                        p += 2 + n
            elif ctype == 0x2005:                     # cel
                layer, x, y, op, ctyp = struct.unpack_from("<HhhBH", body, 0)
                if ctyp == 1:                         # linked
                    src = struct.unpack_from("<H", body, 16)[0]
                    base = cel_by.get((src, layer))
                    if base:
                        c = (layer, base[1], base[2], op, base[4], base[5], base[6])
                        fcels.append(c)
                        cel_by[(fi, layer)] = c
                elif ctyp == 3:
                    wt, ht, bits = struct.unpack_from("<HHH", body, 16)
                    masks = struct.unpack_from("<IIII", body, 22)
                    tiles_raw = zlib.decompress(body[48:])
                    nb = bits // 8
                    vals = [int.from_bytes(tiles_raw[i * nb:(i + 1) * nb], "little") for i in range(wt * ht)]
                    c = (layer, x, y, op, ("map", wt, ht, vals, masks), None, None)
                    fcels.append(c)
                    cel_by[(fi, layer)] = c
                elif ctyp in (0, 2):
                    cw, ch = struct.unpack_from("<HH", body, 16)
                    raw = body[20:]
                    if ctyp == 2:
                        raw = zlib.decompress(raw)
                    px = _cel_pixels(depth, raw, cw, ch, palette, trans_index)
                    c = (layer, x, y, op, px, cw, ch)
                    fcels.append(c)
                    cel_by[(fi, layer)] = c
            elif ctype == 0x2008:                     # external files
                n = struct.unpack_from("<I", body, 0)[0]
                p = 12
                for _k in range(n):
                    eid = struct.unpack_from("<I", body, p)[0]
                    name, p = _str(body, p + 12)
                    externals[eid] = name
            elif ctype == 0x2023:                     # tileset
                tid, ts = _tileset_images(depth, body, palette, trans_index)
                tilesets[tid] = ts
            elif ctype == 0x2022:                     # slice
                n, flags = struct.unpack_from("<II", body, 0)
                name, p = _str(body, 12)
                first = None
                for _k in range(n):
                    fr, sx, sy, sw, sh = struct.unpack_from("<Iiiii", body, p)
                    p += 20
                    center = pivot = None
                    if flags & 1:
                        center = struct.unpack_from("<iiII", body, p)
                        p += 16
                    if flags & 2:
                        pivot = struct.unpack_from("<ii", body, p)
                        p += 8
                    if first is None:
                        first = Slice(name, sx, sy, sw, sh, center, pivot)
                if first:
                    spr.slices.append(first)
            elif ctype == 0x2018:                     # tags
                n = struct.unpack_from("<H", body, 0)[0]
                p = 10
                for _t in range(n):
                    first, last, direction, repeat = struct.unpack_from("<HHBH", body, p)
                    p += 17                           # 2+2+1+2+6 reserved +3 colour +1 extra
                    ln = struct.unpack_from("<H", body, p)[0]
                    name = body[p + 2:p + 2 + ln].decode("utf-8", "replace")
                    p += 2 + ln
                    spr.tags.append(Tag(name, first, last, direction, repeat))
        cels.append(fcels)
        pos += fsize

    # tilesets kept in other files: take the tiles from there
    for tid, ts in tilesets.items():
        if ts["tiles"] is None:
            fid, etid = ts["external"]
            if fid not in externals:
                raise PackError("%s: tileset %d names an external file that is not listed" % (path, tid))
            other = os.path.join(os.path.dirname(os.path.abspath(path)), externals[fid])
            ext = load(other)
            if etid not in ext.tilesets:
                raise PackError("%s: no tileset %d in %s" % (path, etid, externals[fid]))
            src = ext.tilesets[etid]
            if (src["w"], src["h"]) != (ts["w"], ts["h"]):
                raise PackError("%s: tile size differs from the tileset in %s" % (path, externals[fid]))
            ts["tiles"] = src["tiles"]
    spr.tilesets = tilesets

    def visible(li):
        # a layer shows only if it and all its group parents are visible
        flags, ltype, _op, level = layers[li]
        if not flags & 1:
            return False
        want = level
        for j in range(li - 1, -1, -1):
            if layers[j][3] < want and layers[j][1] == 1:
                if not layers[j][0] & 1:
                    return False
                want = layers[j][3]
        return True

    for fi in range(nframes):
        img = Image(w, h)
        order = sorted(cels[fi], key=lambda c: c[0])
        for (layer, x, y, op, px, cw, ch) in order:
            if layer >= len(layers) or layers[layer][1] not in (0, 2) or not visible(layer):
                continue
            if only_layer is not None and spr.layer_names[layer] != only_layer:
                continue
            if cw is None:                            # a tilemap cel: draw its tiles first
                if layer_tileset.get(layer) not in tilesets:
                    raise PackError("%s: tilemap layer without a tileset" % path)
                ts = tilesets[layer_tileset[layer]]
                _tag, wt, ht, vals, masks = px
                px = _tilemap_pixels((wt, ht, vals, masks), ts)
                cw, ch = wt * ts["w"], ht * ts["h"]
            lop = layers[layer][2]
            for yy in range(ch):
                ty = y + yy
                if not 0 <= ty < h:
                    continue
                for xx in range(cw):
                    tx = x + xx
                    if not 0 <= tx < w:
                        continue
                    r, g, b, a = px[(yy * cw + xx) * 4:(yy * cw + xx) * 4 + 4]
                    if a * op * lop // (255 * 255) >= 128:
                        img.px[ty * w + tx] = rgb555(r, g, b)
        spr.frames.append(img)
    return spr


def tag_frames(tag):
    """The frame sequence a tag plays once, pingpong ends excluded on the way back."""
    seq = list(range(tag.first, tag.last + 1))
    if tag.direction == REVERSE:
        seq.reverse()
    elif tag.direction in (PINGPONG, PINGPONG_REVERSE):
        if tag.direction == PINGPONG_REVERSE:
            seq.reverse()
        if len(seq) > 2:
            seq = seq + seq[-2:0:-1]
    return seq
