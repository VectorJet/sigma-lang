"""gba-pack (tools/gba/pack/*.sigs) seen from the Python tests.

The packer is SigScript; the tests keep their Python fixtures and checks.
This module gives them the packer's pieces under the names they used:
`run` runs the gba-pack command, and the namespaces below (png, compress,
palette, tiles, aseprite, tiled, adpcm) ask tools/gba/pack/probe.sigs one
question at a time. A packer error is raised as pack.image.PackError.
"""
import json
import os
import subprocess
import sys
import tempfile
import types

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "tools", "gba"))

from pack.image import Image, PackError   # noqa: E402
from pack.png import encode_rgba          # noqa: E402  (a fixture writer: PNGs for the tests)

SIGC = os.environ.get("SIGC", os.path.join(ROOT, "build", "sigc"))
PACKER = os.path.join(ROOT, "tools", "gba", "pack", "gba-pack.sigs")
PROBE = os.path.join(ROOT, "tools", "gba", "pack", "probe.sigs")


def run(manifest_path, out_dir=None, name=None):
    """Pack a manifest: (the report, the output directory), as pack.pack.run returned."""
    cmd = [SIGC, "run", PACKER, manifest_path, "-q"]
    if out_dir:
        cmd += ["-o", out_dir]
    if name:
        cmd += ["-n", name]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        last = r.stderr.strip().split("\n")[-1] if r.stderr.strip() else ""
        if last.startswith("gba-pack: error: "):
            raise PackError(last[len("gba-pack: error: "):])
        raise RuntimeError("gba-pack failed (exit %d):\n%s" % (r.returncode, r.stderr))
    if out_dir is None:
        with open(manifest_path, "rb") as f:
            text = f.read().decode("utf-8")
        out_dir = os.path.dirname(os.path.abspath(manifest_path))
        spec = _manifest(manifest_path, text)
        opts = spec.get("pack", {})
        out_dir = os.path.join(out_dir, opts.get("out", "."))
        name = name or opts.get("name") or "assets"
    else:
        name = name or _manifest(manifest_path, None).get("pack", {}).get("name") or "assets"
    with open(os.path.join(out_dir, name + ".json")) as f:
        return json.load(f), out_dir


def _manifest(path, text):
    if path.endswith(".json"):
        with open(path) as f:
            return json.load(f)
    import tomllib
    with open(path, "rb") as f:
        return tomllib.load(f)


def _ask(req):
    with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
        json.dump(req, f)
        path = f.name
    try:
        r = subprocess.run([SIGC, "run", PROBE, path], capture_output=True, text=True)
    finally:
        os.unlink(path)
    if r.returncode != 0:
        raise RuntimeError("probe failed (exit %d):\n%s" % (r.returncode, r.stderr))
    out = json.loads(r.stdout)
    if isinstance(out, dict) and "error" in out and len(out) == 1:
        raise PackError(out["error"])
    return out


def _image(d):
    return Image(d["w"], d["h"], d["px"])


def _with_file(data, suffix, fn):
    with tempfile.NamedTemporaryFile(suffix=suffix, delete=False) as f:
        f.write(data)
        path = f.name
    try:
        return fn(path)
    finally:
        os.unlink(path)


# ---- png ----

def _png_decode(data, name="<png>"):
    return _with_file(bytes(data), ".png", lambda p: _image(_ask({"op": "png", "file": p})))


def _png_load(path):
    return _image(_ask({"op": "png", "file": path}))


png = types.SimpleNamespace(decode=_png_decode, load=_png_load, encode_rgba=encode_rgba)

# ---- compress ----

NONE, LZ77, RLE, HUFF = 0, 1, 2, 3


def _c(fn, data, **kw):
    return bytes.fromhex(_ask(dict({"op": "compress", "fn": fn, "data": bytes(data).hex()}, **kw))["data"])


def _huffman(data, bits):
    d = _ask({"op": "compress", "fn": "huffman", "data": bytes(data).hex(), "bits": bits})["data"]
    return None if d is None else bytes.fromhex(d)


def _choose(data, mode):
    if mode is False:
        mode = "none"
    r = _ask({"op": "compress", "fn": "choose", "data": bytes(data).hex(), "mode": mode})
    return r["method"], bytes.fromhex(r["data"])


compress = types.SimpleNamespace(
    NONE=NONE, LZ77=LZ77, RLE=RLE, HUFF=HUFF,
    NAMES={NONE: "none", LZ77: "lz77", RLE: "rle", HUFF: "huffman"},
    lz77=lambda d: _c("lz77", d), rle=lambda d: _c("rle", d), huffman=_huffman,
    unlz77=lambda d: _c("unlz77", d), unrle=lambda d: _c("unrle", d), unhuffman=lambda d: _c("unhuffman", d),
    decompress=lambda d: _c("decompress", d), choose=_choose)

# ---- palette ----


def _reduce(counts, n):
    return _ask({"op": "reduce", "counts": [[c, w] for c, w in counts.items()], "n": n})


class BankPacker:
    """Colour sets into 16-colour banks; solve() returns ({bank: [colour ...]}, {frozenset: bank})."""

    def __init__(self, banks, reserved=(), what="palette"):
        self.banks, self.reserved, self.requests = banks, list(reserved), []

    def request(self, colours):
        key = frozenset(colours)
        self.requests.append(key)
        return key

    def solve(self):
        r = _ask({"op": "banks", "banks": self.banks, "reserved": self.reserved,
                  "requests": [sorted(k) for k in self.requests]})
        return {b: cols for b, cols in r["banks"]}, {k: w for k, w in zip(self.requests, r["where"])}


palette = types.SimpleNamespace(reduce_colours=_reduce, BankPacker=BankPacker)

# ---- tiles ----


def _hflip(t, w=8):
    return tuple(t[y * w + (w - 1 - x)] for y in range(len(t) // w) for x in range(w))


def _vflip(t, w=8):
    h = len(t) // w
    return tuple(t[(h - 1 - y) * w + x] for y in range(h) for x in range(w))


class TileSet:
    """gfx::TileSet, replayed from the start on every call (the sets the tests build are tiny)."""

    def __init__(self, flips=True):
        self.flips, self.adds = flips, []

    def _run(self, bpp=4):
        return _ask({"op": "tileset", "flips": self.flips, "bpp": bpp,
                     "adds": [[bytes(t).hex(), b, u] for t, b, u in self.adds]})

    def add(self, ix, bank):
        self.adds.append((ix, bank, False))
        r = self._run()["results"][-1]
        return (r & 0xFFFFF, (r >> 20) & 1, (r >> 21) & 1)

    def add_unique(self, ix, bank):
        self.adds.append((ix, bank, True))
        return self._run()["results"][-1]

    def __len__(self):
        return self._run()["count"]

    def data(self, bpp):
        return bytes.fromhex(self._run(bpp)["data"])


def _cut(img, tw=8, th=8):
    r = _ask({"op": "cut", "w": img.w, "h": img.h, "px": list(img.px)})
    return r["cols"], r["rows"], [tuple(t) for t in r["tiles"]]


def _entry(tile, hf, vf, bank):
    return _ask({"op": "entry", "tile": tile, "hf": hf, "vf": vf, "bank": bank})


tiles = types.SimpleNamespace(TileSet=TileSet, cut=_cut, hflip=_hflip, vflip=_vflip, entry=_entry)

# ---- aseprite ----


def _ase_load(path, only_layer=None):
    req = {"op": "ase", "file": path}
    if only_layer is not None:
        req["layer"] = only_layer
    r = _ask(req)
    s = types.SimpleNamespace(w=r["w"], h=r["h"], frames=[_image(f) for f in r["frames"]], durations=r["durations"],
                              tags=[types.SimpleNamespace(**t) for t in r["tags"]], slices=[])
    for x in r["slices"]:
        s.slices.append(types.SimpleNamespace(name=x["name"], x=x["x"], y=x["y"], w=x["w"], h=x["h"],
                                              center=tuple(x["center"]) if x["center"] else None,
                                              pivot=tuple(x["pivot"]) if x["pivot"] else None))
    return s


def _tag_frames(t):
    return _ask({"op": "tags", "first": t.first, "last": t.last, "direction": t.direction})


aseprite = types.SimpleNamespace(load=_ase_load, tag_frames=_tag_frames)

# ---- tiled ----

FLIP_H, FLIP_V, FLIP_D = 0x80000000, 0x40000000, 0x20000000


class TiledMap:
    def __init__(self, path, d):
        self.path = path
        self.w, self.h, self.tw, self.th = d["w"], d["h"], d["tw"], d["th"]
        self.origin = tuple(d["origin"])
        self.infinite, self.orientation, self.props = d["infinite"], d["orientation"], d["props"]
        self._pixel_size = tuple(d["pixel_size"])
        self.tilesets = [types.SimpleNamespace(firstgid=t["firstgid"],
                                               anims={int(k): [(v[i], v[i + 1]) for i in range(0, len(v), 2)]
                                                      for k, v in t["anims"].items()})
                         for t in d["tilesets"]]
        self.layers = []
        for l in d["layers"]:
            self.layers.append(types.SimpleNamespace(name=l["name"], kind=l["kind"], gids=l["gids"],
                                                     visible=l["visible"], props=l["props"],
                                                     objects=[dict(o, x=_num(o["x"]), y=_num(o["y"]),
                                                                   w=_num(o["w"]), h=_num(o["h"]))
                                                              for o in l["objects"]]))

    isometric = property(lambda self: self.orientation == "isometric")
    staggered = property(lambda self: self.orientation in ("staggered", "hexagonal"))
    shaped = property(lambda self: self.orientation != "orthogonal")

    def tile_image(self, gid):
        return _image(_ask({"op": "tile", "file": self.path, "gid": gid}))

    def tile_props(self, gid):
        return _ask({"op": "props", "file": self.path, "gid": gid})

    def pixel_size(self):
        return self._pixel_size

    def tile_box(self, tx, ty, dy=0):
        return tuple(_ask({"op": "box", "file": self.path, "tx": tx, "ty": ty, "dy": dy}))

    def iso_top(self, tx, ty, dy=0):
        """The top vertex of isometric tile (tx, ty): the geometry the generated iso_* functions use."""
        return (tx - ty) * self.tw // 2 + self.h * self.tw // 2, (tx + ty) * self.th // 2 + dy


def _num(v):
    return int(v) if float(v).is_integer() else v


def _tiled_load(path):
    return TiledMap(path, _ask({"op": "tiled", "file": path}))


def _render_layer(m, layer, frames=None):
    req = {"op": "render", "file": m.path, "layer": m.layers.index(layer)}
    if frames:
        req["frames"] = [[g, t] for g, t in frames.items()]
    return _image(_ask(req))


tiled = types.SimpleNamespace(load=_tiled_load, render_layer=_render_layer, FLIP_H=FLIP_H, FLIP_V=FLIP_V,
                              FLIP_D=FLIP_D, GID_MASK=0x1FFFFFFF)

# ---- adpcm ----

adpcm = types.SimpleNamespace(
    encode=lambda samples: bytes.fromhex(_ask({"op": "adpcm", "fn": "encode", "samples": list(samples)})),
    decode=lambda data, count: _ask({"op": "adpcm", "fn": "decode", "data": bytes(data).hex(), "count": count}),
    steps_blob=lambda: bytes.fromhex(_ask({"op": "adpcm", "fn": "steps"})))
