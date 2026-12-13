"""Tiled (.tmx / .tmj) map reader: finite orthogonal maps, tile layers, objects."""
import base64
import gzip
import json
import os
import xml.etree.ElementTree as ET
import zlib

from . import png
from .image import Image, PackError

ORIENTATIONS = ('orthogonal', 'isometric', 'staggered', 'hexagonal')
FLIP_H, FLIP_V, FLIP_D = 0x80000000, 0x40000000, 0x20000000
GID_MASK = 0x1FFFFFFF


class Tileset:
    def __init__(self):
        self.firstgid = 1
        self.tw = self.th = 0
        self.columns = 0
        self.count = 0
        self.margin = self.spacing = 0
        self.image = None
        self.props = {}          # local id -> {name: value}
        self.images = None       # image-collection tilesets: local id -> Image
        self.anims = {}          # local id -> [(tile id shown, milliseconds)]
        self._cache = {}

    def tile(self, local):
        """The tile picture for a local id (cached)."""
        if local in self._cache:
            return self._cache[local]
        if self.images is not None:
            if local not in self.images:
                raise PackError("tileset has no tile %d" % local)
            self._cache[local] = self.images[local]
            return self.images[local]
        col, row = local % self.columns, local // self.columns
        x = self.margin + col * (self.tw + self.spacing)
        y = self.margin + row * (self.th + self.spacing)
        t = self.image.crop(x, y, self.tw, self.th)
        self._cache[local] = t
        return t


class Layer:
    def __init__(self, name, kind):
        self.name, self.kind = name, kind
        self.gids = []
        self.objects = []
        self.props = {}
        self.visible = True
        self.chunks = None       # infinite maps: [(x, y, w, h, [gid ...])] in tiles


class TiledMap:
    def __init__(self):
        self.w = self.h = self.tw = self.th = 0
        self.layers = []
        self.tilesets = []
        self.props = {}
        self.orientation = "orthogonal"
        self.staggeraxis = "y"
        self.staggerindex = "odd"
        self.hexside = 0
        self.infinite = False
        self.origin = (0, 0)     # infinite maps: the tile position of the finite map's corner

    def lookup(self, gid):
        """(tileset, local id) for a gid without flip flags, or None for empty."""
        gid &= GID_MASK
        if gid == 0:
            return None
        for ts in sorted(self.tilesets, key=lambda t: -t.firstgid):
            if gid >= ts.firstgid:
                local = gid - ts.firstgid
                if local >= ts.count or (ts.images is not None and local not in ts.images):
                    raise PackError("map references tile %d outside tileset" % gid)
                return ts, local
        raise PackError("map references unknown tile %d" % gid)

    @property
    def isometric(self):
        return self.orientation == "isometric"

    @property
    def staggered(self):
        """Staggered diamonds or hexagons: rows (or columns) shifted by half a tile."""
        return self.orientation in ("staggered", "hexagonal")

    @property
    def shaped(self):
        """Tiles are not on a rectangular grid: attributes follow the tile's centre."""
        return self.orientation != "orthogonal"

    def headroom(self):
        """Pixels tall tiles reach above their cell (everything but orthogonal maps starts the picture there)."""
        tallest = 0
        for l in self.layers:
            if l.kind != "tilelayer":
                continue
            for g in set(l.gids):
                if g & GID_MASK:
                    tallest = max(tallest, self.tile_image(g).h)
        return max(0, tallest - self.th)

    iso_headroom = headroom

    def _shifted(self, i):
        odd = (i & 1) == 1
        return odd == (self.staggerindex == "odd")

    def tile_box(self, tx, ty, dy=0):
        """Top-left of the tile's cell (tw x th) in the map picture; dy is the headroom above the grid."""
        tw, th = self.tw, self.th
        if self.orientation == "orthogonal":
            return tx * tw, ty * th + dy
        if self.isometric:
            return (tx - ty) * tw // 2 + self.h * tw // 2 - tw // 2, (tx + ty) * th // 2 + dy
        s = self.hexside if self.orientation == "hexagonal" else 0
        if self.staggeraxis == "x":
            return tx * ((tw + s) // 2), ty * th + (th // 2 if self._shifted(tx) else 0) + dy
        return tx * tw + (tw // 2 if self._shifted(ty) else 0), ty * ((th + s) // 2) + dy

    def pixel_size(self):
        """(width, height, y offset of the grid) of the map picture."""
        dy = self.headroom() if self.shaped else 0
        if self.orientation == "orthogonal":
            return self.w * self.tw, self.h * self.th, 0
        if self.isometric:
            return (self.w + self.h) * self.tw // 2, (self.w + self.h) * self.th // 2 + dy, dy
        xs = [self.tile_box(x, y, dy) for y in range(min(self.h, 2)) for x in range(self.w)]
        xs += [self.tile_box(x, y, dy) for y in range(max(0, self.h - 2), self.h) for x in range(self.w)]
        xs += [self.tile_box(x, y, dy) for x in range(min(self.w, 2)) for y in range(self.h)]
        xs += [self.tile_box(x, y, dy) for x in range(max(0, self.w - 2), self.w) for y in range(self.h)]
        return max(b[0] for b in xs) + self.tw, max(b[1] for b in xs) + self.th, dy

    def iso_top(self, tx, ty, dy=0):
        """Pixel position of the top vertex of isometric tile (tx, ty)."""
        return (tx - ty) * self.tw // 2 + self.h * self.tw // 2, (tx + ty) * self.th // 2 + dy

    def tile_centre(self, tx, ty, dy=0):
        bx, by = self.tile_box(tx, ty, dy)
        return bx + self.tw // 2, by + self.th // 2

    def frame_image(self, gid, tileid):
        """The picture of animation frame `tileid` of tile `gid` (the gid's flips kept)."""
        r = self.lookup(gid)
        img = r[0].tile(tileid)
        if gid & FLIP_D:
            img = img.transposed()
        if gid & FLIP_H:
            img = img.hflipped()
        if gid & FLIP_V:
            img = img.vflipped()
        return img

    def tile_props(self, gid):
        r = self.lookup(gid)
        return r[0].props.get(r[1], {}) if r else {}

    def tile_image(self, gid):
        """The tile picture with the gid's flip flags applied (None when empty)."""
        r = self.lookup(gid)
        if r is None:
            return None
        img = r[0].tile(r[1])
        if gid & FLIP_D:
            img = img.transposed()
        if gid & FLIP_H:
            img = img.hflipped()
        if gid & FLIP_V:
            img = img.vflipped()
        return img


def _val(s, typ=None):
    if typ == "bool":
        return str(s).lower() == "true"
    if typ in ("int", "object"):
        return int(s)
    if typ == "float":
        return float(s)
    if typ in ("string", "color", "file", None):
        # untyped values from TMX are strings; ints are common, so try them
        if typ is None:
            try:
                return int(s)
            except (TypeError, ValueError):
                pass
        return s
    return s


def _decode_data(text, encoding, compression, expect):
    if encoding == "csv":
        vals = [int(v) for v in text.replace("\n", "").split(",") if v.strip() != ""]
    elif encoding == "base64":
        raw = base64.b64decode(text.strip())
        if compression == "zlib":
            raw = zlib.decompress(raw)
        elif compression == "gzip":
            raw = gzip.decompress(raw)
        elif compression:
            raise PackError("tile data compression %r is not supported (use zlib, gzip or none)" % compression)
        vals = [int.from_bytes(raw[i:i + 4], "little") for i in range(0, len(raw), 4)]
    else:
        raise PackError("unsupported tile data encoding %r" % encoding)
    if len(vals) != expect:
        raise PackError("tile layer has %d tiles, expected %d" % (len(vals), expect))
    return vals


def _load_tileset_dict(d, base_dir):
    ts = Tileset()
    ts.tw, ts.th = d["tilewidth"], d["tileheight"]
    ts.columns = d.get("columns", 0)
    ts.count = d.get("tilecount", 0)
    ts.margin, ts.spacing = d.get("margin", 0), d.get("spacing", 0)
    if "image" not in d:
        # an image-collection tileset: every tile is its own picture (sizes may differ)
        ts.images = {}
        for t in d.get("tiles", []):
            if "image" not in t:
                raise PackError("tileset tile %d has no image" % t["id"])
            ts.images[t["id"]] = png.load(os.path.join(base_dir, t["image"]))
        if not ts.images:
            raise PackError("tileset has neither an image nor tile images")
        ts.count = max(d.get("tilecount", 0), max(ts.images) + 1)
        ts.columns = 1
    else:
        ts.image = png.load(os.path.join(base_dir, d["image"]))
    if ts.images is None and not ts.columns:
        ts.columns = (ts.image.w - 2 * ts.margin + ts.spacing) // (ts.tw + ts.spacing)
    if ts.images is None and not ts.count:
        rows = (ts.image.h - 2 * ts.margin + ts.spacing) // (ts.th + ts.spacing)
        ts.count = ts.columns * rows
    for t in d.get("tiles", []):
        props = {}
        for p in t.get("properties", []):
            props[p["name"]] = p["value"]
        if t.get("type") or t.get("class"):
            props.setdefault("class", t.get("type") or t.get("class"))
        ts.props[t["id"]] = props
        if t.get("animation"):
            ts.anims[t["id"]] = [(f["tileid"], f["duration"]) for f in t["animation"]]
    return ts


def _tsx_to_dict(el):
    d = {"tilewidth": int(el.get("tilewidth")), "tileheight": int(el.get("tileheight")),
         "columns": int(el.get("columns", 0)), "tilecount": int(el.get("tilecount", 0)),
         "margin": int(el.get("margin", 0)), "spacing": int(el.get("spacing", 0)), "tiles": []}
    im = el.find("image")
    if im is not None:
        d["image"] = im.get("source")
    for t in el.findall("tile"):
        props = []
        pe = t.find("properties")
        if pe is not None:
            for p in pe.findall("property"):
                props.append({"name": p.get("name"), "value": _val(p.get("value", p.text or ""), p.get("type"))})
        ent = {"id": int(t.get("id")), "properties": props, "type": t.get("type") or t.get("class")}
        an = t.find("animation")
        if an is not None:
            ent["animation"] = [{"tileid": int(f.get("tileid")), "duration": int(f.get("duration"))} for f in an.findall("frame")]
        ti = t.find("image")
        if ti is not None:
            ent["image"] = ti.get("source")
        d["tiles"].append(ent)
    return d


def _props_xml(el):
    out = {}
    pe = el.find("properties")
    if pe is not None:
        for p in pe.findall("property"):
            out[p.get("name")] = _val(p.get("value", p.text or ""), p.get("type"))
    return out


def _props_json(d):
    return {p["name"]: p["value"] for p in d.get("properties", [])}


def _object(kind_cls, name, x, y, w, h, gid, props):
    return {"class": kind_cls or "", "name": name or "", "x": x, "y": y, "w": w, "h": h,
            "gid": gid, "props": props}


def load(path):
    base = os.path.dirname(os.path.abspath(path))
    m = TiledMap()
    try:
        if path.endswith((".tmj", ".json")):
            with open(path) as f:
                d = json.load(f)
            _from_json(m, d, base)
        else:
            _from_xml(m, ET.parse(path).getroot(), base)
    except OSError as e:
        raise PackError("cannot read %s: %s" % (path, e))
    except (ET.ParseError, json.JSONDecodeError) as e:
        raise PackError("%s: %s" % (path, e))
    return m


def _from_json(m, d, base):
    m.orientation = d.get("orientation", "orthogonal")
    if m.orientation not in ORIENTATIONS:
        raise PackError("unknown Tiled map orientation %r" % m.orientation)
    m.staggeraxis = d.get("staggeraxis", "y")
    m.staggerindex = d.get("staggerindex", "odd")
    m.hexside = d.get("hexsidelength", 0)
    m.infinite = bool(d.get("infinite"))
    m.w, m.h, m.tw, m.th = d.get("width", 0), d.get("height", 0), d["tilewidth"], d["tileheight"]
    m.props = _props_json(d)
    for t in d["tilesets"]:
        if "source" in t:
            src = os.path.join(base, t["source"])
            if src.endswith(".tsx"):
                ts = _load_tileset_dict(_tsx_to_dict(ET.parse(src).getroot()), os.path.dirname(src))
            else:
                with open(src) as f:
                    ts = _load_tileset_dict(json.load(f), os.path.dirname(src))
        else:
            ts = _load_tileset_dict(t, base)
        ts.firstgid = t["firstgid"]
        m.tilesets.append(ts)

    def walk(layers, prefix=""):
        for l in layers:
            if l["type"] == "group":
                walk(l["layers"], prefix + l["name"] + "/")
                continue
            L = Layer(l["name"], l["type"])
            L.visible = l.get("visible", True)
            L.props = _props_json(l)
            if l["type"] == "tilelayer" and m.infinite:
                L.chunks = []
                for c in l.get("chunks", []):
                    if isinstance(c["data"], str):
                        vals = _decode_data(c["data"], l.get("encoding", "base64"), l.get("compression", ""),
                                            c["width"] * c["height"])
                    else:
                        vals = [int(v) & 0xFFFFFFFF for v in c["data"]]
                    L.chunks.append((c["x"], c["y"], c["width"], c["height"], vals))
            elif l["type"] == "tilelayer":
                data = l["data"]
                if isinstance(data, str):
                    L.gids = _decode_data(data, l.get("encoding", "base64"), l.get("compression", ""), m.w * m.h)
                else:
                    L.gids = [int(v) & 0xFFFFFFFF for v in data]
                    if len(L.gids) != m.w * m.h:
                        raise PackError("layer %s: wrong tile count" % l["name"])
            elif l["type"] == "objectgroup":
                for o in l["objects"]:
                    L.objects.append(_object(o.get("type") or o.get("class"), o.get("name"),
                                             o.get("x", 0), o.get("y", 0), o.get("width", 0),
                                             o.get("height", 0), o.get("gid", 0), _props_json(o)))
            else:
                continue
            m.layers.append(L)
    walk(d["layers"])
    if m.infinite:
        _flatten_infinite(m)


def _from_xml(m, root, base):
    m.orientation = root.get("orientation", "orthogonal")
    if m.orientation not in ORIENTATIONS:
        raise PackError("unknown Tiled map orientation %r" % m.orientation)
    m.staggeraxis = root.get("staggeraxis", "y")
    m.staggerindex = root.get("staggerindex", "odd")
    m.hexside = int(root.get("hexsidelength", 0))
    m.infinite = root.get("infinite", "0") == "1"
    m.w, m.h = int(root.get("width", 0)), int(root.get("height", 0))
    m.tw, m.th = int(root.get("tilewidth")), int(root.get("tileheight"))
    m.props = _props_xml(root)
    for t in root.findall("tileset"):
        first = int(t.get("firstgid"))
        if t.get("source"):
            src = os.path.join(base, t.get("source"))
            ts = _load_tileset_dict(_tsx_to_dict(ET.parse(src).getroot()), os.path.dirname(src))
        else:
            ts = _load_tileset_dict(_tsx_to_dict(t), base)
        ts.firstgid = first
        m.tilesets.append(ts)

    def walk(el):
        for l in el:
            if l.tag == "group":
                walk(l)
            elif l.tag == "layer":
                L = Layer(l.get("name"), "tilelayer")
                L.visible = l.get("visible", "1") != "0"
                L.props = _props_xml(l)
                de = l.find("data")
                if m.infinite:
                    L.chunks = []
                    for c in de.findall("chunk"):
                        cw, ch = int(c.get("width")), int(c.get("height"))
                        vals = _decode_data(c.text or "", de.get("encoding", "csv"), de.get("compression", ""), cw * ch)
                        L.chunks.append((int(c.get("x")), int(c.get("y")), cw, ch, [v & 0xFFFFFFFF for v in vals]))
                else:
                    L.gids = [v & 0xFFFFFFFF for v in
                              _decode_data(de.text or "", de.get("encoding", "csv"), de.get("compression", ""), m.w * m.h)]
                m.layers.append(L)
            elif l.tag == "objectgroup":
                L = Layer(l.get("name"), "objectgroup")
                L.visible = l.get("visible", "1") != "0"
                L.props = _props_xml(l)
                for o in l.findall("object"):
                    L.objects.append(_object(o.get("type") or o.get("class"), o.get("name"),
                                             float(o.get("x", 0)), float(o.get("y", 0)),
                                             float(o.get("width", 0)), float(o.get("height", 0)),
                                             int(o.get("gid", 0)), _props_xml(o)))
                m.layers.append(L)
    walk(root)
    if m.infinite:
        _flatten_infinite(m)


def _flatten_infinite(m):
    """Turn chunked layers into one finite grid covering every non-empty tile.

    The corner of the grid is recorded in m.origin (tiles); object positions are
    shifted so that (0, 0) is the corner.
    """
    xs, ys = [], []
    for l in m.layers:
        for (cx, cy, cw, ch, vals) in (l.chunks or []):
            for i, g in enumerate(vals):
                if g & GID_MASK:
                    xs.append(cx + i % cw)
                    ys.append(cy + i // cw)
    if not xs:
        raise PackError("the infinite map has no tiles")
    x0, y0 = min(xs), min(ys)
    m.w, m.h = max(xs) - x0 + 1, max(ys) - y0 + 1
    m.origin = (x0, y0)
    for l in m.layers:
        if l.kind == "tilelayer":
            l.gids = [0] * (m.w * m.h)
            for (cx, cy, cw, ch, vals) in (l.chunks or []):
                for i, g in enumerate(vals):
                    tx, ty = cx + i % cw - x0, cy + i // cw - y0
                    if g & GID_MASK and 0 <= tx < m.w and 0 <= ty < m.h:
                        l.gids[ty * m.w + tx] = g
        else:
            for o in l.objects:
                o["x"] -= x0 * m.tw
                o["y"] -= y0 * m.th


def render_layer(m, layer, frames=None):
    """The whole tile layer as one image. Tiles are anchored on the bottom of their cell (at its left
    edge; isometric ones at its centre), so tiles bigger than the cell overhang upwards. Isometric,
    staggered and hexagonal cells overlap: tiles are drawn row by row, as Tiled does.
    `frames` ({gid: tile id}) swaps animated tiles for one of their frames."""
    frames = frames or {}
    W, H, dy = m.pixel_size()
    img = Image(W, H)
    for ty in range(m.h):
        for tx in range(m.w):
            gid = layer.gids[ty * m.w + tx]
            t = m.frame_image(gid, frames[gid]) if gid in frames else m.tile_image(gid)
            if t is None:
                continue
            bx, by = m.tile_box(tx, ty, dy)
            left = bx + (m.tw - t.w) // 2 if m.isometric else bx
            img.blit(t, left, by + m.th - t.h)
    return img
