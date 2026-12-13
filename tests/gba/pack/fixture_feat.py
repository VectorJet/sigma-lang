#!/usr/bin/env python3
"""Fixtures for gba-pack's newer features, each a ROM project:

    fixture_feat.py OUTDIR      -> OUTDIR/{affine,mixed,rt}/{assets.toml,main.sig,art...}

affine  an 8-bit affine background rotated a quarter turn (screen compared pixel for pixel)
mixed   4-bit and 8-bit backgrounds and sprites together in one palette (screen compared)
rt      run-time checks written to EWRAM: dynamic VRAM allocation, Huffman, ADPCM, a sound
        that stops, an infinite Tiled map with an image-collection tileset, an Aseprite
        tilemap and slices (memory compared by check_rt.py)
"""
import os
import random
import sys

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(here, "..", "..", "..", "tools", "gba"))
from pack import testkit as tk      # noqa: E402
from pack.png import encode_rgba    # noqa: E402


def e555(p):
    c = [(v * 31 + 127) // 255 for v in p]
    return tuple((v << 3) | (v >> 2) for v in c)


def write_expected(path, px):
    rgba = bytearray()
    for p in px:
        rgba += bytes(e555(p)) + b"\xff"
    with open(path, "wb") as f:
        f.write(encode_rgba(240, 160, bytes(rgba)))


def pattern(ncolors, hue):
    """An asymmetric picture function with `ncolors` colours; at most ncolors per 8x8 tile."""
    cols = [((40 + i * 37 + hue) % 256, (200 - i * 29 + hue * 2) % 256, (30 + i * 53) % 256) for i in range(ncolors)]

    def f(x, y):
        if x % 8 == 0 and y % 8 == 0:
            return None                                   # a hole at every tile's corner
        return cols[(x * 3 + y * 5 + (x // 8) * 2 + (y // 8)) % ncolors]
    return f


def write(path, text):
    with open(path, "w") as f:
        f.write(text)


def hang(extra=""):
    return "    limit[1 == 1] {\n        video::wait_vblank[];%s\n    };\n}\n" % extra


def affine(out):
    os.makedirs(os.path.join(out, "art"), exist_ok=True)
    tex = pattern(120, 3)
    tk.write_png(os.path.join(out, "art", "tex.png"), 64, 64, lambda x, y: tex(x, y))
    write(os.path.join(out, "assets.toml"), '[[background]]\nname = "tex"\nsource = "art/tex.png"\naffine = true\n')
    write(os.path.join(out, "main.sig"), """use[gba::video];
use[gba::affine_bg];
use[assets];

func main[] {
    video::mode1[4];
    assets::load_all[];
    assets::tex_show[2, 0];
    // a quarter turn counterclockwise about screen point (120, 80), which shows texture point (32, 32)
    affine_bg::rotate_scale[2, 64, 256, 120, 80, 32, 32];
""" + hang())
    px = [(0, 0, 0)] * (240 * 160)
    # pa = pd = 0, pb = 256, pc = -256 (sin 64 = 256 exactly); X = 32*256 - 256*80, Y = 32*256 + 256*120
    X, Y = 32 * 256 - 256 * 80, 32 * 256 + 256 * 120
    for y in range(160):
        for x in range(240):
            tx, ty = (X + 256 * y) >> 8, (Y - 256 * x) >> 8
            if 0 <= tx < 64 and 0 <= ty < 64:
                p = tex(tx, ty)
                if p:
                    px[y * 240 + x] = p
    write_expected(os.path.join(out, "expected.png"), px)


def mixed(out):
    os.makedirs(os.path.join(out, "art"), exist_ok=True)
    a, b, s4, s8 = pattern(12, 0), pattern(150, 90), pattern(9, 150), pattern(100, 40)
    tk.write_png(os.path.join(out, "art", "bga.png"), 64, 64, lambda x, y: a(x, y))
    tk.write_png(os.path.join(out, "art", "bgb.png"), 64, 64, lambda x, y: b(x, y))
    tk.write_png(os.path.join(out, "art", "s4.png"), 16, 16, lambda x, y: s4(x, y))
    tk.write_png(os.path.join(out, "art", "s8.png"), 16, 16, lambda x, y: s8(x, y))
    write(os.path.join(out, "assets.toml"),
          '[[background]]\nname = "bga"\nsource = "art/bga.png"\nbpp = 4\n'
          '[[background]]\nname = "bgb"\nsource = "art/bgb.png"\nbpp = 8\n'
          '[[sprite]]\nname = "s4"\nsource = "art/s4.png"\nbpp = 4\n'
          '[[sprite]]\nname = "s8"\nsource = "art/s8.png"\nbpp = 8\n')
    write(os.path.join(out, "main.sig"), """use[gba::video];
use[gba::tile];
use[gba::sprite];
use[assets];

func main[] {
    video::mode0[3];
    video::objects[true];
    assets::load_all[];
    assets::bga_show[0, 0];
    assets::bgb_show[1, 1];
    tile::scroll[1, 412, 0];       // bgb appears at x = 100
    sprite::hide_all[];
    assets::s4_place[0, 10, 100, 0];
    assets::s8_place[1, 40, 100, 0];
""" + hang())
    px = [(0, 0, 0)] * (240 * 160)
    for y in range(64):
        for x in range(64):
            for (ox, fn) in ((0, a), (100, b)):
                p = fn(x, y)
                if p:
                    px[y * 240 + ox + x] = p
    for (ox, fn) in ((10, s4), (40, s8)):
        for y in range(16):
            for x in range(16):
                p = fn(x, y)
                if p:
                    px[(100 + y) * 240 + ox + x] = p
    write_expected(os.path.join(out, "expected.png"), px)


def rt(out):
    for d in ("art", "maps"):
        os.makedirs(os.path.join(out, d), exist_ok=True)
    rnd = random.Random(5)
    open(os.path.join(out, "art", "huff.bin"), "wb").write(bytes(rnd.choice([0, 0, 0, 0, 1, 1, 2, 7, 255]) for _ in range(2048)))
    tk.write_wav(os.path.join(out, "art", "tone.wav"), 22050, tk.sweep(22050, 0.3, 300, 2000))
    tk.write_wav(os.path.join(out, "art", "short.wav"), 22050, tk.sweep(22050, 0.25, 600, 900))
    sp = pattern(10, 20)
    tk.write_png(os.path.join(out, "art", "dyn.png"), 32, 16, lambda x, y: sp(x + (16 if x >= 16 else 0), y))
    tk.write_png(os.path.join(out, "art", "fix.png"), 16, 16, lambda x, y: pattern(7, 70)(x, y))
    bg = pattern(13, 110)
    tk.write_png(os.path.join(out, "art", "dynbg.png"), 64, 32, lambda x, y: bg(x, y))
    tk.write_png(os.path.join(out, "art", "fixbg.png"), 32, 32, lambda x, y: pattern(5, 200)(x, y))
    # Aseprite tilemap background with slices, and a sprite with a pivot slice
    t1 = lambda x, y: (200, 30, 30, 255) if x < y else (30, 30, 200, 255)
    t2 = lambda x, y: (30, 200, 30, 255) if (x + y) % 3 else None
    words = [1, 2 | (1 << 29), 1 | (1 << 30), 2 | (1 << 31), 0, 1, 2, 1 | (1 << 29) | (1 << 30)]
    tk.write_ase_tilemap(os.path.join(out, "art", "tm.aseprite"), 8, 8, [lambda x, y: None, t1, t2], 4, 2, words,
                         slices=[("hitbox", 2, 3, 10, 9, (5, 6))])
    # an infinite Tiled map with an image-collection tileset (tiles of two sizes) and chunks away from the origin
    tk.write_png(os.path.join(out, "maps", "a.png"), 16, 16, lambda x, y: (40, 160, 40, 255) if (x + y) % 5 else (20, 100, 20, 255))
    tk.write_png(os.path.join(out, "maps", "b.png"), 16, 16, lambda x, y: (200, 180, 90, 255) if x > 3 else (120, 100, 40, 255))
    tk.write_png(os.path.join(out, "maps", "tall.png"), 16, 32, lambda x, y: (130, 130, 150, 255) if y > 8 else (210, 210, 230, 255) if x % 4 else None)
    ts = {"firstgid": 1, "name": "coll", "tilewidth": 16, "tileheight": 32, "tilecount": 3, "columns": 0,
          "tiles": [{"id": 0, "image": "a.png", "imagewidth": 16, "imageheight": 16},
                    {"id": 1, "image": "b.png", "imagewidth": 16, "imageheight": 16,
                     "properties": [{"name": "terrain", "type": "int", "value": 4}]},
                    {"id": 2, "image": "tall.png", "imagewidth": 16, "imageheight": 32,
                     "properties": [{"name": "collision", "type": "int", "value": 1}]}]}

    def chunk(x, y, vals):
        return {"x": x, "y": y, "width": 4, "height": 4, "data": vals}
    a_, b_, t_ = 1, 2, 3
    ground = [chunk(-4, 0, [a_, a_, b_, a_] * 4), chunk(0, 0, [b_, a_, a_, a_] * 4), chunk(0, 4, [a_, b_, b_, a_] * 4)]
    objs = [chunk(-4, 0, [0, t_, 0, 0] + [0] * 12), chunk(0, 4, [0] * 8 + [0, 0, t_, 0] + [0] * 4)]
    layers = [{"type": "tilelayer", "name": "Ground", "chunks": ground, "startx": -4, "starty": 0, "width": 12, "height": 8},
              {"type": "tilelayer", "name": "Objects", "chunks": objs, "startx": -4, "starty": 0, "width": 12, "height": 8},
              {"type": "objectgroup", "name": "E", "objects": [{"name": "w", "type": "warp", "x": -32, "y": 16, "width": 16, "height": 16,
                                                              "properties": [{"name": "dest_map", "value": 1}]}]}]
    import json
    json.dump({"type": "map", "orientation": "orthogonal", "infinite": True, "width": 0, "height": 0, "tilewidth": 16,
               "tileheight": 16, "tilesets": [ts], "layers": layers}, open(os.path.join(out, "maps", "inf.tmj"), "w"))
    write(os.path.join(out, "assets.toml"), """[pack]
compress = "auto"

[[data]]
name = "huff"
source = "art/huff.bin"
compress = "huffman"

[[audio]]
name = "tone"
source = "art/tone.wav"
codec = "adpcm"
rate = 16384

[[audio]]
name = "shortsnd"
source = "art/short.wav"
rate = 16384

[[sprite]]
name = "dyn"
source = "art/dyn.png"
frame = [16, 16]
dynamic = true

[[sprite]]
name = "fix"
source = "art/fix.png"

[[background]]
name = "dynbg"
source = "art/dynbg.png"
dynamic = true

[[background]]
name = "fixbg"
source = "art/fixbg.png"

[[background]]
name = "tmbg"
source = "art/tm.aseprite"

[[map]]
name = "inf"
source = "maps/inf.tmj"
layers = ["Ground", "Objects"]
grid_compress = "lz77"
""")
    write(os.path.join(out, "main.sig"), """use[gba::regs];
use[gba::video];
use[gba::sprite];
use[gba::tile];
use[gba::map];
use[gba::camera];
use[gba::sound];
use[gba::vram];
use[gba::packed];
use[assets];

const RES: u32 = 33554432;          // EWRAM
const HUFF_DST: u32 = 33570816;     // 0x02004000

func put[i: u32, v: u32] {
    regs::write32[RES + i * 4, v];
}

func all_done[] {
    put[11, 1];       // the test stops here (a breakpoint is at the function's start)
}

func main[] {
    video::mode0[1];
    video::objects[true];
    assets::load_all[];              // claims the static resources, loads the static ones

    // run-time allocation: a sprite and a background take what the packer did not
    expr ok1: bool = assets::dyn_load[];
    put[1, ok1 as u32];
    put[2, assets::dyn_base];
    sprite::hide_all[];
    assets::dyn_place[0, 8, 8, 1];
    expr ok2: bool = assets::dynbg_load[];
    put[3, ok2 as u32];
    put[4, assets::dynbg_char_block];
    put[5, assets::dynbg_screen_block];
    assets::dyn_free[];
    expr ok3: bool = assets::dyn_load[];
    put[6, assets::dyn_base];          // the same slot again after a free
    // exhaust OBJ tiles: how many more 16-tile runs fit?
    mut n: u32 = 0;
    limit[1 == 1] {
        if[vram::alloc_obj[16, 1] < 0] {
            break;
        };
        set n = n + 1;
    };
    put[7, n];
    assets::dyn_free[];                 // back to a clean state for the next checks

    // Huffman data and an ADPCM sound, decoded into EWRAM
    packed::unpack[assets::HUFF_OFFSET, assets::HUFF_METHOD, 2048, HUFF_DST];
    assets::tone_load[];

    // the infinite map: layers, grids unpacked from LZ77 into EWRAM
    expr m: map::game_map = assets::inf_open[];
    map::load[m];
    mut cam: camera::camera = camera::new[0, 0, 240, 160, map::pixels_wide[m], map::pixels_high[m]];
    map::stream[m, cam];
    map::apply_scroll[m, cam];
    assets::tmbg_show[2, 2];
    video::mode0[7];
    put[8, m.warp_count];

    // a sound with a length: plays, then stops by itself
    assets::shortsnd_play[];
    mut frame: u32 = 0;
    mut stopped: u32 = 0;
    limit[frame < 60] {
        video::wait_vblank[];
        set frame = frame + 1;
        expr alive: bool = sound::pcm_update[];
        if[(stopped == 0) && (alive == false)] {
            set stopped = frame;
        };
    };
    put[9, stopped];
    put[10, regs::read16[67109060 + 2] as u32];       // DMA 1 control: enable bit clear once it stopped
    put[0, 1];
    all_done[];
""" + hang())


if __name__ == "__main__":
    out = sys.argv[1]
    for name, fn in (("affine", affine), ("mixed", mixed), ("rt", rt)):
        d = os.path.join(out, name)
        os.makedirs(d, exist_ok=True)
        fn(d)
