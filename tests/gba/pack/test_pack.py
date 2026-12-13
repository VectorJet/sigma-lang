"""Host-side tests for tools/gba/gba-pack (no emulator): python3 tests/gba/pack/test_pack.py"""
import json
import os
import random
import struct
import sys
import tempfile
import unittest
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "..", "tools", "gba"))

sys.path.insert(0, HERE)
from pack import testkit as tk                                                    # noqa: E402
from pack.image import PackError, rgb555                                           # noqa: E402
# the packer under test is tools/gba/pack/*.sigs; sigpack runs it
from sigpack import adpcm, aseprite, compress, palette, png, run, tiled, tiles     # noqa: E402


def slurp(path, mode="r"):
    with open(path, mode) as f:
        return f.read()


def spit(path, data, mode="w"):
    with open(path, mode) as f:
        f.write(data)


def chunk(t, b):
    return struct.pack(">I", len(b)) + t + b + struct.pack(">I", zlib.crc32(t + b) & 0xFFFFFFFF)


def png_bytes(w, h, depth, ctype, rows, plte=None, trns=None, interlace=0):
    out = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, depth, ctype, 0, 0, interlace))
    if plte:
        out += chunk(b"PLTE", plte)
    if trns:
        out += chunk(b"tRNS", trns)
    return out + chunk(b"IDAT", zlib.compress(b"".join(b"\0" + r for r in rows))) + chunk(b"IEND", b"")


class PngTests(unittest.TestCase):
    def test_rgba_roundtrip(self):
        rnd = random.Random(1)
        px = [tuple(rnd.randrange(256) for _ in range(4)) for _ in range(7 * 5)]
        data = tk.encode_rgba(7, 5, bytes(v for p in px for v in p)) if hasattr(tk, "encode_rgba") else \
            png.encode_rgba(7, 5, bytes(v for p in px for v in p))
        img = png.decode(data)
        self.assertEqual((img.w, img.h), (7, 5))
        for i, (r, g, b, a) in enumerate(px):
            self.assertEqual(img.px[i], rgb555(r, g, b) if a >= 128 else -1)

    def test_indexed_2bit_with_transparency(self):
        # 4x1 image, indices 0 1 2 3 packed into one byte
        data = png_bytes(4, 1, 2, 3, [bytes([0b00011011])], plte=bytes([255, 0, 0, 0, 255, 0, 0, 0, 255, 9, 9, 9]),
                         trns=bytes([0]))
        img = png.decode(data)
        self.assertEqual(img.px, [-1, rgb555(0, 255, 0), rgb555(0, 0, 255), rgb555(9, 9, 9)])

    def test_gray16_and_gray_alpha(self):
        img = png.decode(png_bytes(2, 1, 16, 0, [struct.pack(">HH", 0xFFFF, 0)]))
        self.assertEqual(img.px, [rgb555(255, 255, 255), rgb555(0, 0, 0)])
        img = png.decode(png_bytes(2, 1, 8, 4, [bytes([200, 255, 200, 0])]))
        self.assertEqual(img.px, [rgb555(200, 200, 200), -1])

    def test_filters(self):
        rows = [bytes([10, 20, 30]), bytes([1, 2, 3]), bytes([4, 5, 6]), bytes([7, 8, 9]), bytes([2, 2, 2])]
        want = []
        raw = b""
        prev = bytes(3)
        for ft, row in zip(range(5), rows):                       # each filter type once
            line = bytearray()
            for i, v in enumerate(row):
                a = row[i - 1] if i else 0
                b, c = prev[i], (prev[i - 1] if i else 0)
                pred = [0, a, b, (a + b) // 2, (lambda p: a if abs(p - a) <= abs(p - b) and abs(p - a) <= abs(p - c)
                                                else (b if abs(p - b) <= abs(p - c) else c))(a + b - c)][ft]
                line.append((v - pred) & 255)
            raw += bytes([ft]) + bytes(line)
            prev = row
            want.append(row)
        data = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 3, 5, 8, 0, 0, 0, 0)) \
            + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")
        img = png.decode(data)
        self.assertEqual(img.px, [rgb555(v, v, v) for r in want for v in r])

    def test_adam7(self):
        w, h = 5, 5
        grey = [[(x * 40 + y * 3) & 255 for x in range(w)] for y in range(h)]
        passes = [(0, 0, 8, 8), (4, 0, 8, 8), (0, 4, 4, 8), (2, 0, 4, 4), (0, 2, 2, 4), (1, 0, 2, 2), (0, 1, 1, 2)]
        rows = []
        for (x0, y0, dx, dy) in passes:
            for y in range(y0, h, dy):
                row = bytes(grey[y][x] for x in range(x0, w, dx))
                if row:
                    rows.append(row)
        img = png.decode(png_bytes(w, h, 8, 0, rows, interlace=1))
        self.assertEqual(img.px, [rgb555(v, v, v) for r in grey for v in r])

    def test_bad_file(self):
        with self.assertRaises(PackError):
            png.decode(b"not a png")


class CompressTests(unittest.TestCase):
    def corpus(self):
        rnd = random.Random(2)
        yield b""
        yield b"a"
        yield b"abc" * 1000
        yield bytes(5000)
        yield bytes(rnd.randrange(256) for _ in range(3000))
        yield bytes(rnd.choice(b"ab") for _ in range(70000))          # long, repetitive, > 64 KiB
        yield (b"\x00\x11\x22\x33" * 40 + bytes(rnd.randrange(256) for _ in range(40))) * 30

    def test_lz77_roundtrip(self):
        for d in self.corpus():
            self.assertEqual(compress.unlz77(compress.lz77(d)), d)

    def test_rle_roundtrip(self):
        for d in self.corpus():
            self.assertEqual(compress.unrle(compress.rle(d)), d)

    def test_lz77_never_uses_displacement_one(self):
        d = bytes(200) + b"xyxyxyxy" * 50
        c = compress.lz77(d)
        p, n = 4, 0
        size = c[1] | (c[2] << 8) | (c[3] << 16)
        out = 0
        while out < size:
            flags = c[p]; p += 1
            for bit in range(8):
                if out >= size:
                    break
                if flags & (0x80 >> bit):
                    disp = (((c[p] & 15) << 8) | c[p + 1]) + 1
                    self.assertGreaterEqual(disp, 2)
                    out += (c[p] >> 4) + 3; p += 2
                else:
                    out += 1; p += 1

    def test_huffman_roundtrip_and_layout(self):
        rnd = random.Random(4)
        data = [bytes(rnd.choice([0, 0, 0, 1, 2, 3, 255]) for _ in range(400)), bytes([7]) * 64,
                bytes(rnd.randrange(256) for _ in range(256)), bytes(rnd.choice(b"ab") for _ in range(4000))]
        for d in data:
            for bits in (4, 8):
                h = compress.huffman(d, bits)
                if h is None:
                    continue
                self.assertEqual(compress.unhuffman(h), d)
                self.assertEqual((4 + (h[4] + 1) * 2) % 4, 0)       # the bit stream starts on a word
        self.assertIsNone(compress.huffman(b"abc", 8))               # not a multiple of 4
        m, c = compress.choose(data[0], "huffman")
        self.assertEqual(m, compress.HUFF)
        self.assertEqual(compress.decompress(c), data[0])

    def test_adpcm(self):
        import math
        pcm = [int(12000 * math.sin(i / 7.0)) for i in range(800)]
        enc = adpcm.encode(pcm)
        self.assertLessEqual(len(enc), 404)
        dec = adpcm.decode(enc, len(pcm))
        err = max(abs((d << 8) - p) for d, p in zip(dec[40:], pcm[40:]))
        self.assertLess(err, 1200)                                    # a few percent of full scale
        self.assertEqual(len(adpcm.steps_blob()), 89 * 2)

    def test_choose(self):
        flat = bytes(4000)
        m, data = compress.choose(flat, "auto")
        self.assertNotEqual(m, compress.NONE)
        self.assertLess(len(data), 100)
        self.assertEqual(compress.decompress(data), flat)
        rnd = random.Random(3)
        noise = bytes(rnd.randrange(256) for _ in range(500))
        self.assertEqual(compress.choose(noise, "auto"), (compress.NONE, noise))
        self.assertEqual(compress.choose(flat, "none")[0], compress.NONE)
        with self.assertRaises(PackError):
            compress.choose(flat, "zip")


class PaletteTests(unittest.TestCase):
    def test_reduce(self):
        counts = {rgb555(i * 8, 0, 0): 1 for i in range(32)}
        reps = palette.reduce_colours(counts, 4)
        self.assertEqual(len(reps), 4)
        self.assertEqual(palette.reduce_colours({1: 5, 2: 5}, 8), [1, 2])

    def test_bank_packing_merges_and_shares(self):
        pk = palette.BankPacker(16)
        a = pk.request(range(1, 9))          # 8 colours
        b = pk.request(range(5, 12))         # 7 colours, overlaps a: union 11 fits
        c = pk.request([2, 3])               # subset of a
        d = pk.request(range(100, 115))      # 15 colours: needs its own bank
        banks, where = pk.solve()
        self.assertEqual(len(banks), 2)
        self.assertEqual(where[a], where[b])
        self.assertEqual(where[a], where[c])
        self.assertNotEqual(where[a], where[d])
        for key in (a, b, c, d):
            self.assertTrue(key <= set(banks[where[key]]))

    def test_out_of_banks(self):
        pk = palette.BankPacker(2, reserved=[0])
        pk.request(range(1, 16))
        pk.request(range(20, 35))
        with self.assertRaisesRegex(PackError, "out of .* banks"):
            pk.solve()


class TileTests(unittest.TestCase):
    def test_flip_dedup(self):
        ts = tiles.TileSet()
        t = bytes(range(1, 65))
        a = ts.add(t, 3)
        b = ts.add(bytes(tiles.hflip(t)), 3)
        c = ts.add(bytes(tiles.vflip(t)), 3)
        d = ts.add(bytes(tiles.hflip(tiles.vflip(t))), 3)
        self.assertEqual(a, (1, 0, 0))
        self.assertEqual((b, c, d), ((1, 1, 0), (1, 0, 1), (1, 1, 1)))
        self.assertEqual(len(ts), 2)                      # blank + one
        e = ts.add(t, 4)                                  # same pixels, another bank: not shared
        self.assertEqual(e[0], 2)
        self.assertEqual(ts.add(bytes(64), 7)[0], 0)      # blank is the same in every bank

    def test_no_flips_option(self):
        ts = tiles.TileSet(flips=False)
        t = bytes(range(1, 65))
        ts.add(t, 0)
        self.assertEqual(ts.add(bytes(tiles.hflip(t)), 0)[0], 2)

    def test_4bit_packing_and_entry(self):
        ts = tiles.TileSet()
        ts.add(bytes([1, 2] * 32), 0)
        self.assertEqual(ts.data(4)[32:34], bytes([0x21, 0x21]))
        self.assertEqual(tiles.entry(5, 1, 1, 3), 5 | 1024 | 2048 | (3 << 12))
        with self.assertRaises(PackError):
            tiles.entry(1024, 0, 0, 0)

    def test_cut_pads(self):
        img = png.decode(png.encode_rgba(10, 9, bytes([255, 0, 0, 255]) * 90))
        cols, rows, ts = tiles.cut(img)
        self.assertEqual((cols, rows, len(ts)), (2, 2, 4))
        self.assertEqual(ts[1][0], rgb555(255, 0, 0))
        self.assertEqual(ts[1][2], -1)                    # past x = 10


class FormatTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = self.tmp.name

    def tearDown(self):
        self.tmp.cleanup()

    def p(self, *a):
        return os.path.join(self.dir, *a)

    def test_aseprite(self):
        def frame(i):
            return lambda x, y: (i * 60, 100, 200, 255) if x < 4 else None
        tk.write_ase(self.p("s.aseprite"), 8, 8, [frame(i) for i in range(4)], [100, 200, 100, 50],
                     tags=[("run", 0, 3, 0), ("back", 1, 3, 1), ("pp", 0, 3, 2)])
        s = aseprite.load(self.p("s.aseprite"))
        self.assertEqual((s.w, s.h, len(s.frames)), (8, 8, 4))
        self.assertEqual(s.durations, [100, 200, 100, 50])
        self.assertEqual(s.frames[2].px[0], rgb555(120, 100, 200))
        self.assertEqual(s.frames[2].px[7], -1)
        self.assertEqual([t.name for t in s.tags], ["run", "back", "pp"])
        self.assertEqual(aseprite.tag_frames(s.tags[1]), [3, 2, 1])
        self.assertEqual(aseprite.tag_frames(s.tags[2]), [0, 1, 2, 3, 2, 1])

    def test_not_aseprite(self):
        spit(self.p("x.ase"), bytes(200), "wb")
        with self.assertRaises(PackError):
            aseprite.load(self.p("x.ase"))

    def tileset_png(self):
        tk.write_png(self.p("ts.png"), 32, 16, lambda x, y: ((x // 8) * 60 + 20, 50, 50, 255) if (y // 8) % 2 == 0
                     else ((x // 8) * 60 + 20, 200, 50, 255))
        return {"firstgid": 1, "name": "t", "image": "ts.png", "tilewidth": 8, "tileheight": 8, "columns": 4,
                "tilecount": 8, "tiles": [{"id": 1, "properties": [{"name": "collision", "value": 2}]}]}

    def test_tmj_and_tmx_agree(self):
        ts = self.tileset_png()
        gids = [1, 2, 0, 3 | tiled.FLIP_H, 4, 5 | tiled.FLIP_V, 6, 7]
        tk.write_tmj(self.p("m.tmj"), 4, 2, 8, 8, ts, [
            {"type": "tilelayer", "name": "L", "width": 4, "height": 2, "data": gids}])
        import base64
        csv = ",".join(str(g) for g in gids)
        b64 = base64.b64encode(zlib.compress(b"".join(struct.pack("<I", g) for g in gids))).decode()
        for enc, body in (("csv", csv), ('base64" compression="zlib', b64)):
            spit(self.p("m.tmx"),
                '<map version="1.10" orientation="orthogonal" width="4" height="2" tilewidth="8" tileheight="8">'
                '<tileset firstgid="1" name="t" tilewidth="8" tileheight="8" tilecount="8" columns="4">'
                '<image source="ts.png" width="32" height="16"/>'
                '<tile id="1"><properties><property name="collision" type="int" value="2"/></properties></tile></tileset>'
                '<layer id="1" name="L" width="4" height="2"><data encoding="%s">%s</data></layer></map>' % (enc, body))
            a, b = tiled.load(self.p("m.tmj")), tiled.load(self.p("m.tmx"))
            self.assertEqual(a.layers[0].gids, b.layers[0].gids)
            self.assertEqual(b.tile_props(2), {"collision": 2})
            self.assertEqual(a.tile_image(3 | tiled.FLIP_H).px, a.tile_image(3).hflipped().px)
            self.assertEqual(a.tile_image(5 | tiled.FLIP_D | tiled.FLIP_H).px,
                             a.tile_image(5).transposed().hflipped().px)

    def test_tiled_infinite_and_collection(self):
        tk.write_png(self.p("a.png"), 16, 16, lambda x, y: (200, 0, 0, 255))
        tk.write_png(self.p("t.png"), 16, 32, lambda x, y: (0, 200, 0, 255))
        ts = {"firstgid": 1, "name": "c", "tilewidth": 16, "tileheight": 32, "tilecount": 2, "columns": 0,
              "tiles": [{"id": 0, "image": "a.png"}, {"id": 1, "image": "t.png",
                                                       "properties": [{"name": "collision", "value": 1}]}]}
        chunks = [{"x": -16, "y": 16, "width": 16, "height": 16, "data": [0] * 255 + [1]},
                  {"x": 16, "y": 16, "width": 16, "height": 16, "data": [0] * 15 + [2] + [0] * 240}]
        tk.write_tmj(self.p("i.tmj"), 0, 0, 16, 16, ts, [
            {"type": "tilelayer", "name": "G", "chunks": chunks},
            {"type": "objectgroup", "name": "O", "objects": [{"name": "x", "type": "warp", "x": 0, "y": 0}]}])
        d = json.loads(slurp(self.p("i.tmj")))
        d["infinite"] = True
        spit(self.p("i.tmj"), json.dumps(d))
        m = tiled.load(self.p("i.tmj"))
        # tiles at (-1, 31) and (31, 16): the finite map is 33 x 16 tiles starting at (-1, 16)
        self.assertEqual((m.w, m.h, m.origin), (33, 16, (-1, 16)))
        g = m.layers[0].gids
        self.assertEqual((g[15 * 33 + 0], g[0 * 33 + 32]), (1, 2))
        self.assertEqual(m.layers[1].objects[0]["x"], 16)          # shifted by the origin
        self.assertEqual(m.tile_props(2), {"collision": 1})
        img = tiled.render_layer(m, m.layers[0])
        # the 16x32 tile sits on the bottom edge of its cell and reaches up into the row above
        self.assertEqual(img.get(32 * 16 + 3, 8), rgb555(0, 200, 0))
        self.assertEqual(img.get(0 * 16 + 3, 15 * 16 + 3), rgb555(200, 0, 0))
        with self.assertRaisesRegex(PackError, "outside tileset"):
            m.tile_image(3)

    def test_tiled_infinite_tmx_chunks(self):
        tk.write_png(self.p("ts.png"), 16, 16, lambda x, y: (9, 9, 9, 255))
        spit(self.p("i.tmx"),
             '<map orientation="orthogonal" width="0" height="0" tilewidth="16" tileheight="16" infinite="1">'
             '<tileset firstgid="1" name="t" tilewidth="16" tileheight="16" tilecount="1" columns="1">'
             '<image source="ts.png" width="16" height="16"/></tileset>'
             '<layer id="1" name="L" width="0" height="0"><data encoding="csv">'
             '<chunk x="-2" y="-2" width="2" height="2">1,0,0,0</chunk>'
             '<chunk x="2" y="0" width="2" height="2">0,0,0,1</chunk></data></layer></map>')
        m = tiled.load(self.p("i.tmx"))
        self.assertEqual((m.w, m.h, m.origin), (6, 4, (-2, -2)))
        self.assertEqual((m.layers[0].gids[0], m.layers[0].gids[3 * 6 + 5]), (1, 1))

    def test_aseprite_tilemap_and_slices(self):
        red = lambda x, y: (200, 0, 0, 255) if x < 4 else (0, 0, 200, 255)
        tk.write_ase_tilemap(self.p("t.aseprite"), 8, 8, [lambda x, y: None, red], 3, 1,
                             [0, 1, 1 | (1 << 29)], slices=[("hit", 1, 2, 5, 6, (2, 3))])
        s = aseprite.load(self.p("t.aseprite"))
        f = s.frames[0]
        self.assertEqual((f.w, f.h), (24, 8))
        self.assertEqual(f.px[0], -1)                               # tile 0 is empty
        self.assertEqual((f.px[8], f.px[12]), (rgb555(200, 0, 0), rgb555(0, 0, 200)))
        self.assertEqual((f.px[16], f.px[20]), (rgb555(0, 0, 200), rgb555(200, 0, 0)))   # x flip
        sl = s.slices[0]
        self.assertEqual((sl.name, sl.x, sl.y, sl.w, sl.h, sl.pivot), ("hit", 1, 2, 5, 6, (2, 3)))
        self.assertEqual(aseprite.load(self.p("t.aseprite"), "Nothing").frames[0].px.count(-1), 24 * 8)


class PackerTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = self.tmp.name
        tk.write_png(self.p("hero.png"), 32, 16, lambda x, y: ((x // 16) * 100 + 50, 90, 30, 255) if (x % 16) in range(4, 12) and y in range(2, 14) else None)
        tk.write_png(self.p("bg.png"), 32, 16, lambda x, y: (200, 40, 40, 255) if (x // 8 + y // 8) % 2 else (40, 40, 200, 255))
        tk.write_wav(self.p("s.wav"), 8000, tk.sweep(8000, 0.1, 300, 600))

    def tearDown(self):
        self.tmp.cleanup()

    def p(self, *a):
        return os.path.join(self.dir, *a)

    def pack(self, manifest, **kw):
        spit(self.p("m.toml"), manifest)
        return run(self.p("m.toml"), self.p("out"), **kw)

    def test_sprite_background_audio(self):
        rep, out = self.pack('''
[[sprite]]
name = "hero"
source = "hero.png"
frame = [16, 16]
animations = { walk = { frames = [0, 1, 0], ms = [100, 200, 100] }, still = { frames = [1], ms = 50, loop = false } }
[[background]]
name = "bg"
source = "bg.png"
[[audio]]
name = "snd"
source = "s.wav"
rate = 4096
''')
        blob = slurp(self.p("out", "assets.bin"), "rb")
        r = rep["resources"]
        self.assertEqual(r["hero"]["frames"], 2)
        self.assertEqual(r["bg"]["unique_tiles"], 3)        # blank + red + blue (a checkerboard)
        self.assertEqual(r["snd"]["samples"], 410)
        self.assertEqual(r["snd"]["blobs"]["snd_pcm"]["raw"], 412 + 512)         # padded to words, plus a silent tail
        for name, d in r.items():                           # every blob is where the report says
            for label, b in d["blobs"].items():
                self.assertEqual(b["offset"] % 4, 0)
                self.assertLessEqual(b["offset"] + b["stored"], len(blob))
        sig = slurp(self.p("out", "assets.sig"))
        for text in ("HERO_ANIM_WALK", "HERO_ANIM_STILL", "func hero_place[", "func bg_show[", "func snd_play[",
                     "func load_all[", "use[gba::sound];"):
            self.assertIn(text, sig)
        # the animation table: 3 frames, looping, 400 ms = 24 ticks
        off = r["hero"]["blobs"]["hero_anim_walk"]["offset"]
        head, total = struct.unpack_from("<II", blob, off)
        self.assertEqual((head & 0xFFFF, head >> 16, total), (3, 1, 6 + 12 + 6))
        off = r["hero"]["blobs"]["hero_anim_still"]["offset"]
        self.assertEqual(struct.unpack_from("<I", blob, off)[0] >> 16, 0)
        # palette banks: hero and background colours were packed, bank 0 slot 0 is transparent
        pal = blob[:r["hero"]["blobs"]["hero_gfx"]["offset"]]
        self.assertEqual(pal[0:2], bytes(2))

    def test_compression_round_trips_in_blob(self):
        tk.write_png(self.p("flat.png"), 64, 64, lambda x, y: (10, 200, 10, 255))
        rep, _ = self.pack('[[background]]\nname = "flat"\nsource = "flat.png"\n')
        blob = slurp(self.p("out", "assets.bin"), "rb")
        for label, b in rep["resources"]["flat"]["blobs"].items():
            if b["method"] != "none":
                data = compress.decompress(blob[b["offset"]:b["offset"] + b["stored"]])
                self.assertEqual(len(data), b["raw"])

    def test_tiles_shared_across_flips(self):
        # a 16x16 picture made of one asymmetric tile in all four orientations
        base = [(x * 30 + 10, y * 30 + 10, 40, 255) for y in range(8) for x in range(8)]

        def px(x, y):
            tx, ty = x % 8, y % 8
            if (x // 8) % 2:
                tx = 7 - tx
            if (y // 8) % 2:
                ty = 7 - ty
            return base[ty * 8 + tx]
        tk.write_png(self.p("f.png"), 16, 16, px)
        rep, _ = self.pack('[[background]]\nname = "f"\nsource = "f.png"\n')
        self.assertEqual(rep["resources"]["f"]["unique_tiles"], 2)
        rep, _ = self.pack('[[background]]\nname = "f"\nsource = "f.png"\nflips = false\n')
        self.assertEqual(rep["resources"]["f"]["unique_tiles"], 5)

    def test_shared_palette_across_assets(self):
        # two sprites of 8 colours each fit one bank together; a third of 15 needs another
        def mk(name, lo, n):
            tk.write_png(self.p(name), 8, 8, lambda x, y: (lo + x * 8, 0, 0, 255) if x < n else None)
        mk("a.png", 10, 8)
        mk("b.png", 120, 6)
        tk.write_png(self.p("c.png"), 16, 16, lambda x, y: (x * 16, 255 - y * 16, 128, 255))
        rep, _ = self.pack('[[sprite]]\nname="a"\nsource="a.png"\n[[sprite]]\nname="b"\nsource="b.png"\n'
                           '[[sprite]]\nname="c"\nsource="c.png"\n')
        r = rep["resources"]
        self.assertEqual(r["a"]["palette_bank"], r["b"]["palette_bank"])
        self.assertNotEqual(r["a"]["palette_bank"], r["c"]["palette_bank"])
        self.assertEqual(len(rep["palettes"]["obj"]["banks"]), 2)

    def test_vram_and_obj_tiles_do_not_overlap(self):
        rep, _ = self.pack('[[sprite]]\nname="s1"\nsource="hero.png"\nframe=[16,16]\n'
                           '[[sprite]]\nname="s2"\nsource="hero.png"\nframe=[16,16]\n'
                           '[[background]]\nname="bg"\nsource="bg.png"\n')
        spans = sorted((o["first_tile"], o["first_tile"] + o["tiles"]) for o in rep["obj_tiles"])
        for (a0, a1), (b0, b1) in zip(spans, spans[1:]):
            self.assertLessEqual(a1, b0)
        self.assertEqual(rep["resources"]["s1"]["obj_tile"], 0)
        self.assertEqual(rep["resources"]["s2"]["obj_tile"], 8)

    def test_bitmap_mode_starts_sprites_at_512(self):
        rep, _ = self.pack('[pack]\nmode = "bitmap"\n[[sprite]]\nname="s"\nsource="hero.png"\nframe=[16,16]\n')
        self.assertEqual(rep["resources"]["s"]["obj_tile"], 512)

    def test_errors(self):
        tk.write_png(self.p("odd.png"), 12, 12, lambda x, y: (1, 2, 3, 255))
        with self.assertRaisesRegex(PackError, "hardware sprite size"):
            self.pack('[[sprite]]\nname="o"\nsource="odd.png"\n')
        rep, _ = self.pack('[[sprite]]\nname="o"\nsource="odd.png"\npad=true\n')
        self.assertEqual(rep["resources"]["o"]["width"], 16)
        tk.write_png(self.p("rich.png"), 8, 8, lambda x, y: (x * 30, y * 30, 7, 255))
        with self.assertRaisesRegex(PackError, "15 plus transparent|allows 15"):
            self.pack('[[sprite]]\nname="r"\nsource="rich.png"\nquantize=false\n')
        rep, _ = self.pack('[[sprite]]\nname="r"\nsource="rich.png"\n')       # quantized instead
        self.assertEqual(rep["resources"]["r"]["unique_frames"], 1)
        with self.assertRaisesRegex(PackError, "no name"):
            self.pack('[[sprite]]\nsource="rich.png"\n')
        with self.assertRaisesRegex(PackError, "used twice"):
            self.pack('[[sprite]]\nname="x"\nsource="hero.png"\nframe=[16,16]\n[[background]]\nname="x"\nsource="bg.png"\n')
        with self.assertRaisesRegex(PackError, "cannot read"):
            self.pack('[[background]]\nname="m"\nsource="missing.png"\n')

    def test_bg_too_big_and_reserved_banks(self):
        tk.write_png(self.p("huge.png"), 520, 8, lambda x, y: (1, 2, 3, 255))
        with self.assertRaisesRegex(PackError, "at most 512x512"):
            self.pack('[[background]]\nname="h"\nsource="huge.png"\n')
        rep, _ = self.pack('[pack]\nreserve_bg_banks=[0]\n[[background]]\nname="b"\nsource="bg.png"\n')
        self.assertNotIn("0", rep["palettes"]["bg"]["banks"])

    def test_map(self):
        ts = {"firstgid": 1, "name": "t", "image": "tiles.png", "tilewidth": 16, "tileheight": 16, "columns": 3,
              "tilecount": 3, "tiles": [
                  {"id": 1, "properties": [{"name": "collision", "value": 2}, {"name": "terrain", "value": 5}]},
                  {"id": 2, "properties": [{"name": "above_objects", "value": True}]}]}
        tk.write_png(self.p("tiles.png"), 48, 16, lambda x, y: [(10, 200, 10, 255), (20, 20, 200, 255), (200, 20, 20, 255)][x // 16])
        W, H = 5, 3
        ground = [1] * (W * H)
        ground[7] = 2                                       # water: collision 2
        top = [0] * (W * H)
        top[3] = 3
        coll = [0] * (W * H)
        coll[12] = 1
        layers = [{"type": "tilelayer", "name": n, "width": W, "height": H, "data": d}
                  for n, d in (("Ground", ground), ("Top", top), ("Hit", coll))]
        layers.append({"type": "objectgroup", "name": "E", "objects": [
            {"name": "w", "type": "warp", "x": 16, "y": 32, "width": 16, "height": 16,
             "properties": [{"name": "dest_map", "value": 3}, {"name": "dest_x", "value": 8}]},
            {"name": "s", "type": "script", "x": 0, "y": 0, "properties": [{"name": "kind", "value": "frame"},
                                                                          {"name": "script", "value": 9}]}]})
        tk.write_tmj(self.p("m.tmj"), W, H, 16, 16, ts, layers)
        rep, _ = self.pack('[[map]]\nname="m"\nsource="m.tmj"\ncollision_layer="Hit"\n')
        m = rep["resources"]["m"]
        self.assertEqual((m["width_metatiles"], m["height_metatiles"]), (5, 3))
        self.assertEqual(m["layers"], ["Ground", "Top"])
        blob = slurp(self.p("out", "assets.bin"), "rb")
        b = m["blobs"]
        attr = struct.unpack_from("<%dI" % m["metatiles"], blob, b["m_attributes"]["offset"])
        grid = struct.unpack_from("<%dH" % (W * H), blob, b["m_layer0"]["offset"])
        top_grid = struct.unpack_from("<%dH" % (W * H), blob, b["m_layer1"]["offset"])
        self.assertEqual(attr[0], 0)                                    # id 0 is empty
        self.assertEqual(attr[grid[7]] & 0xFFFF, 2 | (5 << 8))          # water: collision, terrain
        self.assertEqual(attr[grid[12]] & 0xFF, 1)                      # the collision layer merged in
        self.assertEqual(attr[grid[0]] & 0xFF, 0)
        self.assertTrue(attr[top_grid[3]] >> 24 & 128)                  # above objects
        self.assertEqual(top_grid[0], 0)                                # nothing there: empty metatile
        sig = slurp(self.p("out", "assets.sig"))
        self.assertIn("map::warp_new[16, 32, 3, 8, 0, 0]", sig)
        self.assertIn("map::script_new[1, 9]", sig)
        self.assertIn("const M_BG_MASK: u16 = 3;", sig)

    def test_mixed_depth_shares_palette(self):
        def rich(n, hue):
            return lambda x, y: ((x * 9 + hue) % 256, (y * 11 + hue * 2) % 256, (x * y + n) % 256, 255) if (x + y) % 4 else None
        tk.write_png(self.p("s4.png"), 16, 16, lambda x, y: (200, 40 + x * 4, 40, 255) if x < 5 else None)
        tk.write_png(self.p("s8.png"), 16, 16, rich(3, 40))
        rep, out = self.pack('[[sprite]]\nname="s4"\nsource="s4.png"\nbpp=4\n[[sprite]]\nname="s8"\nsource="s8.png"\nbpp=8\n')
        blob = slurp(self.p("out", "assets.bin"), "rb")
        banks = [int(b) for b in rep["palettes"]["obj"]["banks"]]
        self.assertEqual(banks, [0])
        # the 8-bit palette starts in the first bank the 4-bit art does not use
        off = rep["resources"]["s8"]["blobs"]["s8_gfx"]["offset"]
        gfx = blob[off:off + 32]
        self.assertTrue(all(v == 0 or v >= 16 for v in gfx))
        self.assertGreater(rep["palettes"]["obj"]["colours_8bit"], 16)

    def test_compressed_map_grids(self):
        tk.write_png(self.p("tiles.png"), 32, 16, lambda x, y: [(10, 200, 10, 255), (20, 20, 200, 255)][x // 16])
        ts = {"firstgid": 1, "name": "t", "image": "tiles.png", "tilewidth": 16, "tileheight": 16, "columns": 2,
              "tilecount": 2}
        tk.write_tmj(self.p("m.tmj"), 20, 20, 16, 16, ts, [
            {"type": "tilelayer", "name": "L", "width": 20, "height": 20, "data": [1] * 400}])
        rep, _ = self.pack('[pack]\newram = [33619968, 4096]\n[[map]]\nname="m"\nsource="m.tmj"\ngrid_compress="lz77"\n')
        b = rep["resources"]["m"]["blobs"]["m_layer0"]
        self.assertEqual(b["method"], "lz77")
        self.assertLess(b["stored"], 150)
        self.assertEqual(rep["ewram_grids"][0]["address"], 33619968)
        sig = slurp(self.p("out", "assets.sig"))
        self.assertIn("packed::unpack[%d, 1, 800, 33619968]" % b["offset"], sig)
        with self.assertRaisesRegex(PackError, "EWRAM grid buffer"):
            self.pack('[pack]\newram = [33619968, 64]\n[[map]]\nname="m"\nsource="m.tmj"\ngrid_compress="lz77"\n')

    def test_affine_background(self):
        tk.write_png(self.p("a.png"), 72, 40, lambda x, y: (x * 3, y * 6, 90, 255))
        rep, _ = self.pack('[[background]]\nname="a"\nsource="a.png"\naffine=true\n')
        a = rep["resources"]["a"]
        self.assertTrue(a["affine"])
        self.assertEqual(a["size"], "128x128")                       # 9 tiles across -> 16 x 16 tile map
        sig = slurp(self.p("out", "assets.sig"))
        self.assertIn("const A_SIZE: u16 = 0;", sig)
        self.assertIn("(0 << 13)", sig)
        blob = slurp(self.p("out", "assets.bin"), "rb")
        mb = a["blobs"]["a_map"]
        grid = compress.decompress(blob[mb["offset"]:mb["offset"] + mb["stored"]]) if mb["method"] != "none" \
            else blob[mb["offset"]:mb["offset"] + mb["raw"]]
        self.assertEqual(len(grid), 16 * 16)
        self.assertEqual(grid[9], 0)                                 # past the picture: the blank tile
        with self.assertRaisesRegex(PackError, "always 8-bit"):
            self.pack('[[background]]\nname="a"\nsource="a.png"\naffine=true\nbpp=4\n')
        tk.write_png(self.p("big.png"), 1032, 8, lambda x, y: (1, 1, 1, 255))
        with self.assertRaisesRegex(PackError, "1024x1024"):
            self.pack('[[background]]\nname="a"\nsource="big.png"\naffine=true\n')
        rnd = random.Random(1)
        tk.write_png(self.p("noisy.png"), 128, 128, lambda x, y: (rnd.randrange(256), rnd.randrange(256), 0, 255))
        with self.assertRaisesRegex(PackError, "at most 256"):
            self.pack('[[background]]\nname="a"\nsource="noisy.png"\naffine=true\n')

    def test_dynamic_resources(self):
        rep, _ = self.pack('[[sprite]]\nname="st"\nsource="hero.png"\nframe=[16,16]\n'
                           '[[sprite]]\nname="dy"\nsource="hero.png"\nframe=[16,16]\ndynamic=true\n'
                           '[[background]]\nname="bg"\nsource="bg.png"\ndynamic=true\n')
        sig = slurp(self.p("out", "assets.sig"))
        self.assertIn("func dy_load[] return[bool]", sig)
        self.assertIn("func bg_load[] return[bool]", sig)
        self.assertIn("vram::alloc_obj[DY_TILES_NEEDED, 1]", sig)
        self.assertIn("vram::alloc_bg[BG_TILE_SLOTS, 512]", sig)
        self.assertNotIn("    dy_load[];", sig)                          # load_all leaves dynamic ones alone
        self.assertIn("    st_load[];", sig)
        self.assertIn("vram::reserve_obj[0, 8]", sig)                  # the static sprite is claimed
        owners = [o["owner"] for o in rep["obj_tiles"]]
        self.assertNotIn("dy", owners)
        tk.write_png(self.p("t.png"), 16, 16, lambda x, y: (1, 2, 3, 255))
        tk.write_tmj(self.p("m.tmj"), 1, 1, 16, 16, {"firstgid": 1, "name": "t", "image": "t.png", "tilewidth": 16,
                                                     "tileheight": 16, "columns": 1, "tilecount": 1},
                     [{"type": "tilelayer", "name": "L", "width": 1, "height": 1, "data": [1]}])
        rep, _ = self.pack('[[map]]\nname="m"\nsource="m.tmj"\ndynamic=true\n')
        sig = slurp(self.p("out", "assets.sig"))
        self.assertIn("func m_open[] return[bool]", sig)
        self.assertIn("vram::alloc_bg[M_TILE_SLOTS, 512]", sig)
        self.assertIn("func m_close[]", sig)
        self.assertEqual(rep["bg_vram"], [])                          # nothing placed at pack time

    def test_audio_codecs_and_limits(self):
        tk.write_wav(self.p("long.wav"), 8000, [0.0] * 100000)
        with self.assertRaisesRegex(PackError, "whole samples"):
            self.pack('[[audio]]\nname="l"\nsource="long.wav"\nrate=16384\n')          # too long for the sample counter: streamed, so a frame rate
        rep, _ = self.pack('[[audio]]\nname="a"\nsource="s.wav"\ncodec="adpcm"\nrate=8000\n'
                           '[[audio]]\nname="b"\nsource="s.wav"\nrate=8000\nloop=true\n')
        sig = slurp(self.p("out", "assets.sig"))
        self.assertIn("const ADPCM_STEPS: u32", sig)
        self.assertIn("sound::pcm_play_n[A_BUFFER, A_RATE, A_SAMPLES, false]", sig)
        self.assertIn("B_SAMPLES, true]", sig)
        r = rep["resources"]
        self.assertEqual(r["a"]["codec"], "adpcm")
        self.assertLess(r["a"]["blobs"]["a_pcm"]["raw"], r["b"]["blobs"]["b_pcm"]["raw"] // 2 + 8)
        self.assertEqual(r["b"]["blobs"]["b_pcm"]["raw"], 800)             # a looping sound has no silent tail
        self.assertEqual(r["a"]["blobs"]["a_pcm"]["raw"] % 4, 0)

    def test_managed_sprite_descriptor(self):
        rep, _ = self.pack('''
[[sprite]]
name = "hero"
source = "hero.png"
frame = [16, 16]
managed = true
animations = { walk = { frames = [0, 1, 0], ms = [100, 200, 100] }, still = { frames = [1], ms = 50, loop = false } }
pivot = [8, 15]
[[sprite]]
name = "other"
source = "hero.png"
frame = [16, 16]
''')
        blob = slurp(self.p("out", "assets.bin"), "rb")
        h = rep["resources"]["hero"]
        self.assertTrue(h["managed"])
        self.assertFalse(h["streamed"])
        b = h["blobs"]
        d = struct.unpack_from("<10I", blob, b["hero_sheet"]["offset"])
        self.assertEqual(d[0], b["hero_gfx"]["offset"])
        self.assertEqual(d[1] & 255, 0 if b["hero_gfx"]["method"] == "none" else d[1] & 255)
        self.assertEqual(d[1] >> 8, b["hero_gfx"]["raw"])
        self.assertEqual(d[2], b["hero_frames"]["offset"])
        self.assertEqual((d[3] & 0xFFFF, d[3] >> 16), (2, 2))                     # frames, clips
        self.assertEqual((d[4] & 255, (d[4] >> 8) & 255, (d[4] >> 16) & 255, d[4] >> 24), (0, 1, 4, 0))
        self.assertEqual(d[5], b["hero_palette"]["offset"])
        self.assertEqual(d[6], 8)                                                 # 2 unique frames x 4 tiles
        self.assertEqual((d[8], d[9]), (b["hero_clip_walk"]["offset"], b["hero_clip_still"]["offset"]))
        # clips hold sheet frame numbers and tick counts
        off = b["hero_clip_walk"]["offset"]
        head, total, e0, e1, e2 = struct.unpack_from("<5I", blob, off)
        self.assertEqual((head, total), (3 | (1 << 16), 6 + 12 + 6))
        self.assertEqual((e0, e1, e2), (0 | (6 << 16), 1 | (12 << 16), 0 | (6 << 16)))
        # a private palette: slot 0 transparent, colours of this sprite only
        pal = struct.unpack_from("<16H", blob, b["hero_palette"]["offset"])
        self.assertEqual(pal[0], 0)
        self.assertEqual(sum(1 for c in pal if c), 2)
        # the sheet takes no static video memory and no static palette bank
        self.assertEqual(rep["resources"]["hero"]["obj_tile"], 0)
        self.assertEqual(rep["resources"]["other"]["obj_tile"], 0)               # the static one starts at 0
        self.assertEqual(rep["palettes"]["obj"]["banks"], {"0": rep["palettes"]["obj"]["banks"]["0"]})
        sig = slurp(self.p("out", "assets.sig"))
        for text in ("const HERO_SHEET: u32 = %d;" % b["hero_sheet"]["offset"], "const HERO_CLIP_WALK: u32 = 0;",
                     "const HERO_CLIP_STILL: u32 = 1;", "func hero_load[] return[i32]", "actor::sheet_load[HERO_SHEET]",
                     "actor::set_origin[a, -8, -15];", "use[gba::actor];", "vram::reserve_pal_obj[0]"):
            self.assertIn(text, sig)
        self.assertNotIn("    hero_load[];", sig)                                  # load_all leaves managed sheets alone
        self.assertIn("    other_load[];", sig)

    def test_managed_streaming_policy(self):
        tk.write_png(self.p("big.png"), 64 * 5, 64, lambda x, y: ((x // 64) * 40 + 10, (x + y) % 200, 50, 255))
        rep, _ = self.pack('[[sprite]]\nname="b"\nsource="big.png"\nframe=[64,64]\nmanaged=true\n')
        r = rep["resources"]["b"]
        self.assertTrue(r["streamed"])                                            # 5 frames x 64 tiles > 256: streamed by default
        self.assertEqual(r["blobs"]["b_gfx"]["method"], "none")                   # frames are copied one at a time: never compressed
        blob = slurp(self.p("out", "assets.bin"), "rb")
        d = struct.unpack_from("<5I", blob, r["blobs"]["b_sheet"]["offset"])
        self.assertEqual(d[4] >> 24, 1)
        self.assertEqual((d[4] >> 16) & 255, 64)
        tk.write_png(self.p("small.png"), 32, 16, lambda x, y: (x * 5, 9, 9, 255))
        rep, _ = self.pack('[[sprite]]\nname="s"\nsource="small.png"\nframe=[16,16]\nmanaged=true\nstream=true\n')
        self.assertTrue(rep["resources"]["s"]["streamed"])
        rep, _ = self.pack('[[sprite]]\nname="s"\nsource="small.png"\nframe=[16,16]\nmanaged=true\n')
        self.assertFalse(rep["resources"]["s"]["streamed"])

    def test_managed_errors(self):
        with self.assertRaisesRegex(PackError, "4-bit"):
            self.pack('[[sprite]]\nname="h"\nsource="hero.png"\nframe=[16,16]\nmanaged=true\nbpp=8\n')
        with self.assertRaisesRegex(PackError, "drop dynamic"):
            self.pack('[[sprite]]\nname="h"\nsource="hero.png"\nframe=[16,16]\nmanaged=true\ndynamic=true\n')

    def test_audio_streaming(self):
        tk.write_wav(self.p("long.wav"), 22050, [0.0] * 100000)
        rep, _ = self.pack('[[audio]]\nname="l"\nsource="long.wav"\nrate=18157\ncodec="adpcm"\n')    # > 65535 samples: streams
        a = rep["resources"]["l"]
        self.assertEqual((a["stream"], a["per_frame"], a["rate"]), (True, 304, 18157))
        self.assertGreater(a["samples"], 65535)
        sig = slurp(self.p("out", "assets.sig"))
        self.assertIn("stream::start[0, L_OFFSET, L_SAMPLES, L_PER_FRAME, L_CODEC, false, ADPCM_STEPS]", sig)
        self.assertIn("use[gba::stream];", sig)
        rep, _ = self.pack('[[audio]]\nname="s"\nsource="s.wav"\nstream=true\nrate=18000\n')       # snapped to 18157
        self.assertEqual(rep["resources"]["s"]["rate"], 18157)
        self.assertEqual(rep["resources"]["s"]["samples"] % 304, 0)                                       # whole frames
        self.assertTrue(any("snapped" in w for w in rep["warnings"]))
        with self.assertRaisesRegex(PackError, "whole samples"):
            self.pack('[[audio]]\nname="s"\nsource="s.wav"\nstream=true\nrate=20000\n')

    def test_dynamic_palette(self):
        tk.write_png(self.p("rich.png"), 16, 16, lambda x, y: (10 + x * 15, 20 + y * 12, 90, 255) if x < 8 else (200, 40 + y * 9, 30 + x, 255))
        rep, _ = self.pack('[[background]]\nname="bg"\nsource="rich.png"\ndynamic_palette=true\n'
                           '[[sprite]]\nname="sp"\nsource="bg.png"\ndynamic_palette=true\n')
        self.assertEqual(rep["palettes"]["bg"]["banks"], {})                      # no static bank was taken
        self.assertEqual(rep["palettes"]["obj"]["banks"], {})
        sig = slurp(self.p("out", "assets.sig"))
        for text in ("func bg_pal_load[] return[bool]", "func bg_load[] return[bool]", "packed::remap_banks[",
                     "mut sp_bank: u16;", "func sp_palette_load[] return[bool]", "BG_PAL_BANKS: u32 ="):
            self.assertIn(text, sig)
        self.assertNotIn("    bg_load[];", sig)                                     # load_all leaves it for the game
        blob = slurp(self.p("out", "assets.bin"), "rb")
        off = rep["resources"]["bg"]["blobs"]["bg_palette"]["offset"]
        self.assertEqual(struct.unpack_from("<H", blob, off)[0], 0)                # slot 0 transparent
        tk.write_png(self.p("deep.png"), 16, 16, lambda x, y: (x * 16, y * 16, 7, 255))
        # 8-bit art works too: its colours are numbered 1..K and mapped to entries of banks taken at run time
        rep, _ = self.pack('[[background]]\nname="bg"\nsource="deep.png"\nbpp=8\ndynamic_palette=true\n'
                           '[[sprite]]\nname="sp"\nsource="deep.png"\nbpp=8\ndynamic_palette=true\n')
        self.assertEqual(rep["palettes"]["bg"]["colours_8bit"], 0)                  # nothing static
        sig = slurp(self.p("out", "assets.sig"))
        for text in ("mut bg_pal8: array[u8, 256];", "packed::remap_pixels8[", "func sp_load[] return[bool]",
                     "BG_PAL_COLOURS: u32 = "):
            self.assertIn(text, sig)
        self.assertNotIn("    sp_load[];", sig)
        blob = slurp(self.p("out", "assets.bin"), "rb")
        pb = rep["resources"]["bg"]["blobs"]["bg_palette"]
        self.assertEqual(pb["raw"] % 4, 0)
        # tile data uses colour numbers 1..K only
        gfx = rep["resources"]["bg"]["blobs"]["bg_tiles"]
        data = compress.decompress(blob[gfx["offset"]:gfx["offset"] + gfx["stored"]]) if gfx["method"] != "none" else blob[gfx["offset"]:gfx["offset"] + gfx["raw"]]
        k = (pb["raw"] // 2) if pb["raw"] else 0
        self.assertLessEqual(max(data), k)

    def test_panels(self):
        tk.write_ase(self.p("p.aseprite"), 24, 24, [lambda x, y: (x * 10, y * 10, 80, 255)], [100],
                     slices=[("win", 0, 0, 24, 24, None, (8, 8, 8, 8)), ("plain", 0, 0, 24, 24, None, None)])
        rep, _ = self.pack('[[panel]]\nname="w"\nsource="p.aseprite"\nslice="win"\n')
        r = rep["resources"]["w"]
        self.assertEqual((r["grid"], r["margins"]), ([3, 3], [1, 1, 1, 1]))
        sig = slurp(self.p("out", "assets.sig"))
        self.assertIn("func w_draw[", sig)
        self.assertIn("W_MIN_W: u32 = 3;", sig)
        with self.assertRaisesRegex(PackError, "no centre"):
            self.pack('[[panel]]\nname="w"\nsource="p.aseprite"\nslice="plain"\n')
        with self.assertRaisesRegex(PackError, "name the slice"):
            self.pack('[[panel]]\nname="w"\nsource="p.aseprite"\n')
        tk.write_ase(self.p("q.aseprite"), 24, 24, [lambda x, y: (1, 2, 3, 255)], [100],
                     slices=[("odd", 0, 0, 24, 24, None, (5, 8, 8, 8))])
        with self.assertRaisesRegex(PackError, "multiple of 8"):
            self.pack('[[panel]]\nname="w"\nsource="q.aseprite"\nslice="odd"\n')
        # a PNG works with an explicit rect and centre
        tk.write_png(self.p("p.png"), 24, 24, lambda x, y: (x * 10, y * 10, 80, 255))
        rep, _ = self.pack('[[panel]]\nname="w"\nsource="p.png"\nrect=[0,0,24,24]\ncenter=[8,8,8,8]\n')
        self.assertEqual(rep["resources"]["w"]["margins"], [1, 1, 1, 1])
        with self.assertRaisesRegex(PackError, "give center"):
            self.pack('[[panel]]\nname="w"\nsource="p.png"\nrect=[0,0,24,24]\n')

    def test_aseprite_external_tileset(self):
        t1 = lambda x, y: (200, 0, 0, 255) if x < 4 else (0, 0, 200, 255)
        tk.write_ase_tileset_file(self.p("tiles.aseprite"), 8, 8, [lambda x, y: None, t1])
        tk.write_ase_tilemap(self.p("map.aseprite"), 8, 8, [lambda x, y: None, t1], 2, 1, [1, 1 | (1 << 29)], external="tiles.aseprite")
        s = aseprite.load(self.p("map.aseprite"))
        f = s.frames[0]
        self.assertEqual((f.px[0], f.px[4]), (rgb555(200, 0, 0), rgb555(0, 0, 200)))
        self.assertEqual((f.px[8], f.px[12]), (rgb555(0, 0, 200), rgb555(200, 0, 0)))      # the second cell is flipped
        os.remove(self.p("tiles.aseprite"))
        with self.assertRaises(PackError):
            aseprite.load(self.p("map.aseprite"))                     # the file it points to is gone

    def test_tiled_isometric_and_animation(self):
        def diamonds(x, y):                                  # two 32x16 diamonds side by side: red, green
            dx, dy = abs((x % 32) - 15.5) / 16.0, abs(y - 7.5) / 8.0
            return None if dx + dy > 1 else ((200, 0, 0, 255) if x < 32 else (0, 200, 0, 255))
        tk.write_png(self.p("d.png"), 64, 16, diamonds)
        ts = {"firstgid": 1, "name": "d", "image": "d.png", "tilewidth": 32, "tileheight": 16, "columns": 2, "tilecount": 2,
              "tiles": [{"id": 0, "animation": [{"tileid": 0, "duration": 100}, {"tileid": 1, "duration": 200}]}]}
        tk.write_tmj(self.p("i.tmj"), 3, 2, 32, 16, ts, [{"type": "tilelayer", "name": "L", "width": 3, "height": 2, "data": [1, 2, 0, 0, 2, 1]}])
        d = json.loads(slurp(self.p("i.tmj")))
        d["orientation"] = "isometric"
        spit(self.p("i.tmj"), json.dumps(d))
        m = tiled.load(self.p("i.tmj"))
        self.assertTrue(m.isometric)
        self.assertEqual(m.pixel_size(), ((3 + 2) * 16, (3 + 2) * 8, 0))
        self.assertEqual(m.iso_top(0, 0), (2 * 16, 0))
        self.assertEqual(m.iso_top(2, 1), ((2 - 1) * 16 + 2 * 16, (2 + 1) * 8))
        self.assertEqual(m.layers[0].gids[0], 1)
        self.assertEqual(m.tilesets[0].anims, {0: [(0, 100), (1, 200)]})
        img = tiled.render_layer(m, m.layers[0])
        X, Y = m.iso_top(0, 0)                                          # tile (0,0) is red: its diamond centre
        self.assertEqual(img.get(X, Y + 8), rgb555(200, 0, 0))
        X, Y = m.iso_top(1, 0)                                          # tile (1,0) is green
        self.assertEqual(img.get(X, Y + 8), rgb555(0, 200, 0))
        self.assertEqual(img.get(0, 0), -1)                             # outside the diamonds
        self.assertEqual(tiled.render_layer(m, m.layers[0], {1: 1}).get(*[v for v in (m.iso_top(0, 0)[0], m.iso_top(0, 0)[1] + 8)]),
                         rgb555(0, 200, 0))                             # animation frame 1 swapped in
        # an animated tile of an isometric map: the pictures of the cells it touches change over its cycle
        rep, _ = self.pack('[[map]]\nname="m"\nsource="i.tmj"\n')
        self.assertGreaterEqual(rep["resources"]["m"]["animated_tiles"], 1)
        # TMX animation syntax
        spit(self.p("a.tmx"),
             '<map orientation="orthogonal" width="1" height="1" tilewidth="16" tileheight="16">'
             '<tileset firstgid="1" name="t" tilewidth="16" tileheight="16" tilecount="2" columns="2">'
             '<image source="d2.png" width="32" height="16"/>'
             '<tile id="0"><animation><frame tileid="0" duration="100"/><frame tileid="1" duration="50"/></animation></tile></tileset>'
             '<layer id="1" name="L" width="1" height="1"><data encoding="csv">1</data></layer></map>')
        tk.write_png(self.p("d2.png"), 32, 16, lambda x, y: (9, 9, 9, 255))
        m2 = tiled.load(self.p("a.tmx"))
        self.assertEqual(m2.tilesets[0].anims, {0: [(0, 100), (1, 50)]})

    def test_animated_map_pack(self):
        tk.write_png(self.p("w.png"), 64, 16, lambda x, y: ((30 + 50 * (x // 16), 90, 200, 255) if (x + y) % 3 else (10, 20, 100 + 30 * (x // 16), 255)))
        ts = {"firstgid": 1, "name": "w", "image": "w.png", "tilewidth": 16, "tileheight": 16, "columns": 4, "tilecount": 4,
              "tiles": [{"id": 1, "animation": [{"tileid": 1, "duration": 100}, {"tileid": 2, "duration": 50}, {"tileid": 3, "duration": 100}]}]}
        tk.write_tmj(self.p("m.tmj"), 4, 2, 16, 16, ts, [{"type": "tilelayer", "name": "L", "width": 4, "height": 2, "data": [1, 2, 2, 1, 1, 1, 2, 0]}])
        rep, _ = self.pack('[[map]]\nname="pond"\nsource="m.tmj"\n')
        r = rep["resources"]["pond"]
        self.assertEqual(r["animated_tiles"], 1)
        blob = slurp(self.p("out", "assets.bin"), "rb")
        b = r["blobs"]
        head, total, e0, e1, e2 = struct.unpack_from("<5I", blob, b["pond_anim0_clip"]["offset"])
        self.assertEqual((head, total, e0, e1, e2), (3 | (1 << 16), 6 + 3 + 6, 0 | (6 << 16), 1 | (3 << 16), 2 | (6 << 16)))
        self.assertEqual(b["pond_anim0_frames"]["raw"], 3 * 128)                   # 3 frames of 4 tiles
        sig = slurp(self.p("out", "assets.sig"))
        self.assertIn("func pond_animate[ticks: u32]", sig)
        self.assertIn("mut pond_anim_last: array[u32, 1];", sig)

    def test_sprite_patch(self):
        pic = lambda x, y: ((x // 8) * 60 + 20, (y // 8) * 60 + 20, 90, 255)
        tk.write_ase(self.p("a.aseprite"), 24, 24, [pic], [100], slices=[("p", 0, 0, 24, 24, None, (8, 8, 8, 8))])
        tk.write_ase(self.p("b.aseprite"), 32, 24, [pic], [100], slices=[("p", 0, 0, 32, 24, None, (8, 8, 16, 8))])
        rep, _ = self.pack('[[patch]]\nname="a"\nsource="a.aseprite"\nslice="p"\n[[patch]]\nname="b"\nsource="b.aseprite"\nslice="p"\n')
        blob = slurp(self.p("out", "assets.bin"), "rb")
        a, b = rep["resources"]["a"], rep["resources"]["b"]
        va = struct.unpack_from("<81H", blob, a["blobs"]["a_variants"]["offset"])
        # the middle cell (1,1) of a one-cell middle has all nine shapes; a corner only the 1x1
        centre = va[(1 * 3 + 1) * 9:(1 * 3 + 1) * 9 + 9]
        self.assertTrue(all(v != 0xFFFF for v in centre))
        corner = va[0:9]
        self.assertEqual([v != 0xFFFF for v in corner], [True] + [False] * 8)
        # edge cells: only the shapes along their free axis
        top = va[(0 * 3 + 1) * 9:(0 * 3 + 1) * 9 + 9]
        self.assertEqual([v != 0xFFFF for v in top], [True, True, True, False, False, False, False, False, False])
        vb = struct.unpack_from("<%dH" % (4 * 3 * 9), blob, b["blobs"]["b_variants"]["offset"])
        # a two-cell period across the middle: its cells are single columns, so only tall shapes (mid height 1)
        self.assertEqual(sum(1 for v in vb[(1 * 4 + 1) * 9:(1 * 4 + 1) * 9 + 9] if v != 0xFFFF), 3)
        self.assertEqual(sum(1 for v in vb[(0 * 4 + 1) * 9:(0 * 4 + 1) * 9 + 9] if v != 0xFFFF), 1)   # a top-edge cell of a period-2 middle: 1x1 only
        sig = slurp(self.p("out", "assets.sig"))
        self.assertIn("func a_draw[first: u32, x: i32, y: i32, w: u32, h: u32] return[u32]", sig)
        self.assertIn("use[gba::patch];", sig)
        self.assertIn("    a_load[];", sig)

    def test_staggered_and_hexagonal_geometry(self):
        tk.write_png(self.p("h.png"), 32, 32, lambda x, y: (1, 2, 3, 255))
        ts = {"firstgid": 1, "name": "h", "image": "h.png", "tilewidth": 32, "tileheight": 32, "columns": 1, "tilecount": 1}
        for orient, axis, index, side, expect in (
                ("hexagonal", "y", "odd", 16, {(0, 0): (0, 0), (1, 0): (32, 0), (0, 1): (16, 24), (0, 2): (0, 48)}),
                ("hexagonal", "x", "even", 16, {(0, 0): (0, 16), (1, 0): (24, 0), (2, 0): (48, 16), (0, 1): (0, 48)}),
                ("staggered", "y", "odd", 0, {(0, 1): (16, 16), (1, 1): (48, 16), (0, 2): (0, 32)})):
            tk.write_tmj(self.p("m.tmj"), 3, 3, 32, 32, ts, [{"type": "tilelayer", "name": "L", "width": 3, "height": 3, "data": [1] * 9}])
            d = json.loads(slurp(self.p("m.tmj")))
            d.update(orientation=orient, staggeraxis=axis, staggerindex=index)
            if side:
                d["hexsidelength"] = side
            spit(self.p("m.tmj"), json.dumps(d))
            m = tiled.load(self.p("m.tmj"))
            self.assertTrue(m.staggered and m.shaped)
            for (tx, ty), box in expect.items():
                self.assertEqual(m.tile_box(tx, ty), box, "%s %s %s tile (%d,%d)" % (orient, axis, index, tx, ty))
        # the picture covers every tile
        w, h, dy = m.pixel_size()
        self.assertGreaterEqual(w, m.tile_box(2, 2)[0] + 32)
        self.assertGreaterEqual(h, m.tile_box(2, 2)[1] + 32)
        rep, _ = self.pack('[[map]]\nname="m"\nsource="m.tmj"\n')
        sig = slurp(self.p("out", "assets.sig"))
        self.assertIn("func m_tile_at_x[px: i32, py: i32] return[i32]", sig)
        self.assertIn("M_SIDE: i32 = 0;", sig)

    def test_animation_timeline(self):
        def diamonds(x, y):
            return (40 + 30 * (x // 32), 90, 150 + 10 * (x // 32), 255) if abs(x % 32 - 15.5) / 16.0 + abs(y - 7.5) / 8.0 <= 1 else None
        tk.write_png(self.p("t.png"), 32 * 7, 16, diamonds)
        anims = [{"id": 2, "animation": [{"tileid": 2, "duration": 100}, {"tileid": 3, "duration": 100}, {"tileid": 4, "duration": 100}]},
                 {"id": 5, "animation": [{"tileid": 5, "duration": 100}, {"tileid": 6, "duration": 100}]}]
        ts = {"firstgid": 1, "name": "t", "image": "t.png", "tilewidth": 32, "tileheight": 16, "columns": 7, "tilecount": 7, "tiles": anims}
        tk.write_tmj(self.p("m.tmj"), 3, 3, 32, 16, ts, [{"type": "tilelayer", "name": "L", "width": 3, "height": 3,
                                                          "data": [1, 3, 6, 1, 1, 1, 6, 1, 3]}])
        d = json.loads(slurp(self.p("m.tmj")))
        d["orientation"] = "isometric"
        spit(self.p("m.tmj"), json.dumps(d))
        rep, _ = self.pack('[[map]]\nname="m"\nsource="m.tmj"\n')
        blob = slurp(self.p("out", "assets.bin"), "rb")
        clips = [b for k, b in rep["resources"]["m"]["blobs"].items() if k.endswith("_clip")]
        self.assertGreaterEqual(len(clips), 2)
        for c in clips:
            head, total = struct.unpack_from("<II", blob, c["offset"])
            self.assertEqual(head >> 16, 1)                                      # looping
            self.assertIn(total, (6, 12, 18, 36))                                # a cell's own cycle, not always the 36 of the map
        # animations whose cycles share no small multiple are refused
        anims[1]["animation"] = [{"tileid": 5, "duration": 1000 * 7 // 6 + 17}, {"tileid": 6, "duration": 900}]
        anims[0]["animation"] = [{"tileid": 2, "duration": 1013}, {"tileid": 3, "duration": 1019}]
        ts["tiles"] = anims
        tk.write_tmj(self.p("m.tmj"), 3, 3, 32, 16, ts, [{"type": "tilelayer", "name": "L", "width": 3, "height": 3,
                                                          "data": [1, 3, 6, 1, 1, 1, 6, 1, 3]}])
        d = json.loads(slurp(self.p("m.tmj")))
        d["orientation"] = "isometric"
        spit(self.p("m.tmj"), json.dumps(d))
        with self.assertRaisesRegex(PackError, "period of"):
            self.pack('[[map]]\nname="m"\nsource="m.tmj"\n')

    def test_map_errors(self):
        ts = {"firstgid": 1, "name": "t", "image": "tiles.png", "tilewidth": 16, "tileheight": 16, "columns": 1,
              "tilecount": 1}
        tk.write_png(self.p("tiles.png"), 16, 16, lambda x, y: (1, 2, 3, 255))
        layers = [{"type": "tilelayer", "name": "L%d" % i, "width": 1, "height": 1, "data": [1]} for i in range(5)]
        tk.write_tmj(self.p("m.tmj"), 1, 1, 16, 16, ts, layers)
        with self.assertRaisesRegex(PackError, "4 backgrounds"):
            self.pack('[[map]]\nname="m"\nsource="m.tmj"\n')
        with self.assertRaisesRegex(PackError, "no tile layer named"):
            self.pack('[[map]]\nname="m"\nsource="m.tmj"\nlayers=["Nope"]\n')


if __name__ == "__main__":
    unittest.main()
