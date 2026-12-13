#!/usr/bin/env python3
"""Fixtures for the later gba-pack features (one ROM project each), with their checks.

    fixture_more.py OUTDIR              writes OUTDIR/{panel,...}/
    fixture_more.py --check NAME DUMP OUTDIR
"""
import json
import os
import struct
import sys

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(here, "..", "..", "..", "tools", "gba"))
from pack import adpcm, aseprite, png, testkit as tk, tiled, verify   # noqa: E402
from pack.image import Image, rgb555                                    # noqa: E402


def write(path, text):
    with open(path, "w") as f:
        f.write(text)


def hang():
    return "    limit[1 == 1] {\n        video::wait_vblank[];\n    };\n}\n"


# ─────────────────────────────── nine-patch panels ───────────────────────────────

def panel_pic(x, y):
    # asymmetric, a distinct colour per 8x8 cell, a mark in each cell's corner
    cx, cy = x // 8, y // 8
    if x % 8 == 0 and y % 8 == 0:
        return (255, 255, 255, 255)
    return (40 + cx * 50, 60 + cy * 70, 120 + (x % 8) * 12, 255)


PANELS = [(1, 1, 6, 4), (10, 2, 12, 6), (2, 10, 4, 3), (12, 12, 9, 5)]       # tx, ty, w, h


def panel(out):
    os.makedirs(os.path.join(out, "art"), exist_ok=True)
    tk.write_ase(os.path.join(out, "art", "frame.aseprite"), 32, 24, [panel_pic], [100],
                 slices=[("window", 0, 0, 32, 24, None, (8, 8, 16, 8))])
    write(os.path.join(out, "assets.toml"), '[[panel]]\nname = "win"\nsource = "art/frame.aseprite"\nslice = "window"\n')
    draws = "".join("    assets::win_draw[sb, 32, 32, %d, %d, %d, %d];\n" % p for p in PANELS)
    write(os.path.join(out, "main.sig"), """use[gba::video];
use[gba::tile];
use[assets];

func all_done[] {
    video::wait_vblank[];
}

func main[] {
    video::mode0[1];
    assets::load_all[];
    tile::configure[0, 0, assets::WIN_CHAR_BLOCK, 28, tile::SIZE_32X32, tile::BPP_4];
    expr sb: u32 = tile::screen_block[28];
""" + draws + "    all_done[];\n" + hang())


def check_panel(dump, out):
    hw = verify.Hw(dump)
    plane = hw.bg(0)
    src = png_or_ase(os.path.join(out, "art", "frame.aseprite"))
    want = Image(256, 256)
    left, right, top, bottom = 1, 1, 1, 1
    for (tx, ty, w, h) in PANELS:
        for j in range(h):
            for i in range(w):
                # an independent statement of the nine-patch rule, by region
                sx = i if i < left else (4 - (w - i)) if i >= w - right else 1 + (i - 1) % 2
                sy = j if j < top else (3 - (h - j)) if j >= h - bottom else 1
                want.blit(src.crop(sx * 8, sy * 8, 8, 8), (tx + i) * 8, (ty + j) * 8)
    return verify.diff(plane, want, "panel plane")


def png_or_ase(path):
    return aseprite.load(path).frames[0]



# ───────────────────────────── streamed audio ─────────────────────────────

STREAM_N = 304


def stream(out):
    os.makedirs(os.path.join(out, "art"), exist_ok=True)
    tk.write_wav(os.path.join(out, "art", "long.wav"), 22050, tk.sweep(22050, 4.5, 200, 3000))
    tk.write_wav(os.path.join(out, "art", "short.wav"), 18157, tk.sweep(18157, 5 * STREAM_N / 18157.0, 400, 900))
    tk.write_wav(os.path.join(out, "art", "wrap.wav"), 18157, tk.sweep(18157, 1000 / 18157.0, 500, 1500))
    tk.write_wav(os.path.join(out, "art", "drone.wav"), 10512, tk.sweep(10512, 1000 / 10512.0, 100, 400))
    write(os.path.join(out, "assets.toml"), """[[audio]]
name = "long"
source = "art/long.wav"
codec = "adpcm"
rate = 18157

[[audio]]
name = "short"
source = "art/short.wav"
stream = true
rate = 18157

[[audio]]
name = "drone"
source = "art/drone.wav"
stream = true
loop = true
rate = 10512
voice = 1

[[audio]]
name = "wrap"
source = "art/wrap.wav"
codec = "adpcm"
stream = true
loop = true
rate = 18157
""")
    write(os.path.join(out, "main.sig"), """use[gba::regs];
use[gba::video];
use[gba::dma];
use[gba::stream];
use[assets];

const RES: u32 = 33554432;

func put[i: u32, v: u32] {
    regs::write32[RES + i * 4, v];
}

func run[frames: u32] {
    limit[f = 0][f < frames as i64][f += 1] {
        video::wait_vblank[];
        stream::frame[];
    };
}

func all_done[] {
    put[39, 1];
}

func main[] {
    video::mode0[0];
    assets::load_all[];

    // 1: a sound of 80000+ samples, ADPCM, on voice 0, and a looping PCM drone on voice 1 at another
    // rate, both for 40 frames
    assets::long_play[];
    assets::drone_play[];
    run[40];
    put[0, stream::position[0]];
    put[1, stream::underruns[0]];
    put[2, stream::playing[0] as u32];
    put[7, stream::position[1]];
    put[8, stream::underruns[1]];
    put[9, stream::playing[1] as u32];
    dma::copy32[33558528, stream::STREAM_BUFFERS, 704];      // 0x02001000: a copy of all four buffers
    stream::stop[0];
    stream::stop[1];

    // 2: raw PCM that ends: five frames of sound, then it stops by itself
    assets::short_play[];
    run[12];
    put[3, stream::playing[0] as u32];
    put[4, stream::underruns[0]];

    // 3: a looping ADPCM sound shorter than four frames wraps inside a frame
    assets::wrap_play[];
    run[10];
    put[5, stream::position[0]];
    put[6, stream::playing[0] as u32];
    dma::copy32[33562624, stream::STREAM_BUFFERS, 352];      // 0x02002000
    all_done[];
""" + hang())


def check_stream(dump, out):
    hw = verify.Hw(dump)
    rep = json.load(open(os.path.join(out, "assets.json")))
    blob = open(os.path.join(out, "assets.bin"), "rb").read()
    res = struct.unpack_from("<10I", hw.ewram, 0)
    bad = 0

    def check(name, got, want):
        nonlocal bad
        if got != want:
            print("FAIL %s: got %r, want %r" % (name, got, want))
            bad += 1
    L = rep["resources"]["long"]
    check("long sound is longer than the 65535 sample timer limit", L["samples"] > 65535, True)
    check("long is streamed", (L["stream"], L["per_frame"], L["rate"]), (True, 304, 18157))
    off = L["blobs"]["long_pcm"]["offset"]
    ref = [v & 255 for v in adpcm.decode(blob[off:], L["samples"])]
    F = 40
    check("position", res[0], (F + 1) * STREAM_N)
    check("no underruns", res[1], 0)
    check("still playing", res[2], 1)
    snap = hw.ewram[0x1000:0x1000 + 4 * 704]
    bufs = [snap[0:STREAM_N], snap[704:704 + STREAM_N]]
    frame = lambda k: bytes(ref[k * STREAM_N:(k + 1) * STREAM_N])
    check("the sounding buffer holds frame %d" % (F - 1), bytes(bufs[(F - 1) % 2]), frame(F - 1))
    check("the idle buffer holds frame %d" % F, bytes(bufs[F % 2]), frame(F))
    # voice 1: a PCM drone at 10512 Hz (176 samples a frame) looping through 6 frames of padded data
    D = rep["resources"]["drone"]
    check("drone is voice 1 at its own rate", (D["voice"], D["per_frame"], D["rate"]), (1, 176, 10512))
    dn = D["per_frame"]
    off = D["blobs"]["drone_pcm"]["offset"]
    dref = list(blob[off:off + D["samples"]])
    check("drone position", res[7], ((F + 1) * dn) % D["samples"])
    check("drone has no underruns, still plays", (res[8], res[9]), (0, 1))
    b1 = [snap[1408:1408 + dn], snap[2112:2112 + dn]]
    dwrap = lambda k: bytes(dref[(k * dn + i) % D["samples"]] for i in range(dn))
    check("drone frame %d" % (F - 1), bytes(b1[(F - 1) % 2]), dwrap(F - 1))
    check("drone frame %d" % F, bytes(b1[F % 2]), dwrap(F))
    S = rep["resources"]["short"]
    check("short is raw PCM in whole frames", (S["codec"], S["samples"] % STREAM_N), ("pcm", 0))
    check("a sound that ends stops", res[3], 0)
    check("no underruns (short)", res[4], 0)
    W = rep["resources"]["wrap"]
    off = W["blobs"]["wrap_pcm"]["offset"]
    ref = [v & 255 for v in adpcm.decode(blob[off:], W["samples"])]
    n = W["samples"]
    F = 10
    check("looping position", res[5], ((F + 1) * STREAM_N) % n)
    check("looping still playing", res[6], 1)
    snap = hw.ewram[0x2000:0x2000 + 2 * 704]
    bufs = [snap[0:STREAM_N], snap[704:704 + STREAM_N]]
    wrapped = lambda k: bytes(ref[(k * STREAM_N + i) % n] for i in range(STREAM_N))
    check("wrapped frame %d" % (F - 1), bytes(bufs[(F - 1) % 2]), wrapped(F - 1))
    check("wrapped frame %d" % F, bytes(bufs[F % 2]), wrapped(F))
    return bad


# ──────────────────────────── isometric maps ─────────────────────────────

ISO_W, ISO_H = 6, 5
ISO_COLOURS = [(60, 170, 60), (210, 190, 120), (50, 100, 220), (140, 70, 150)]       # grass, path, water, rock


def diamond(colour, tw=32, th=16):
    def f(x, y):
        dx, dy = abs(x - (tw - 1) / 2.0) / (tw / 2.0), abs(y - (th - 1) / 2.0) / (th / 2.0)
        return colour + (255,) if dx + dy <= 1.0 else None
    return f


def iso_ground():
    g = [1] * (ISO_W * ISO_H)
    for y in range(ISO_H):
        for x in range(ISO_W):
            g[y * ISO_W + x] = 1 if (x + y) % 3 else (2 if (x * 2 + y) % 4 else 3)
    g[2 * ISO_W + 3] = 3 + 1                 # water: collision 2 (gid 4 = tile id 3)
    return g


def iso(out):
    os.makedirs(os.path.join(out, "art"), exist_ok=True)
    pics = [diamond(c) for c in ISO_COLOURS]
    tk.write_png(os.path.join(out, "art", "ground.png"), 128, 16, lambda x, y: pics[x // 32](x % 32, y))

    def tree(x, y):                                      # 32 x 32, anchored on its cell's bottom: a trunk and a round crown
        if 12 <= x < 20 and y >= 20:
            return (110, 70, 30, 255)
        if (x - 15.5) ** 2 + (y - 11) ** 2 <= 90:
            return (20, 110, 30, 255)
        return None
    tk.write_png(os.path.join(out, "art", "tree.png"), 32, 32, tree)
    ts1 = {"firstgid": 1, "name": "ground", "image": "../art/ground.png", "imagewidth": 128, "imageheight": 16,
           "tilewidth": 32, "tileheight": 16, "columns": 4, "tilecount": 4,
           "tiles": [{"id": 2, "properties": [{"name": "collision", "type": "int", "value": 2}]}]}
    ts2 = {"firstgid": 5, "name": "tree", "tilewidth": 32, "tileheight": 32, "tilecount": 1, "columns": 0,
           "tiles": [{"id": 0, "image": "../art/tree.png", "imagewidth": 32, "imageheight": 32,
                      "properties": [{"name": "collision", "type": "int", "value": 1}]}]}
    # gid 3 = tile id 2 = water (collision 2); gid 4 = rock
    ground = [1 + ((x + y) % 2) for y in range(ISO_H) for x in range(ISO_W)]
    ground[2 * ISO_W + 3] = 3
    ground[4 * ISO_W + 1] = 4
    trees = [0] * (ISO_W * ISO_H)
    trees[1 * ISO_W + 4] = 5
    trees[3 * ISO_W + 2] = 5
    layers = [{"type": "tilelayer", "name": "Ground", "width": ISO_W, "height": ISO_H, "data": ground},
              {"type": "tilelayer", "name": "Trees", "width": ISO_W, "height": ISO_H, "data": trees},
              {"type": "objectgroup", "name": "E", "objects": [
                  {"name": "w", "type": "warp", "x": 32, "y": 16, "width": 0, "height": 0,
                   "properties": [{"name": "dest_map", "value": 5}]}]}]
    d = {"type": "map", "orientation": "isometric", "width": ISO_W, "height": ISO_H, "tilewidth": 32, "tileheight": 16,
         "infinite": False, "tilesets": [ts1, ts2], "layers": layers}
    os.makedirs(os.path.join(out, "maps"), exist_ok=True)
    json.dump(d, open(os.path.join(out, "maps", "iso.tmj"), "w"))
    write(os.path.join(out, "assets.toml"), '[[map]]\nname = "isle"\nsource = "maps/iso.tmj"\ncollision_target = "Ground"\n')
    write(os.path.join(out, "main.sig"), """use[gba::regs];
use[gba::video];
use[gba::map];
use[gba::camera];
use[assets];

const RES: u32 = 33554432;

func put[i: u32, v: u32] {
    regs::write32[RES + i * 4, v];
}

func puti[i: u32, v: i32] {
    regs::write32[RES + i * 4, ((v & 65535) as u32) | ((((v >> 16) & 65535) as u32) << 16)];
}

func all_done[] {
    put[39, 1];
}

func main[] {
    video::mode0[3];
    assets::load_all[];
    expr m: map::game_map = assets::isle_open[];
    map::load[m];
    mut cam: camera::camera = camera::new[0, 0, 240, 160, map::pixels_wide[m], map::pixels_high[m]];
    map::stream[m, cam];
    map::apply_scroll[m, cam];
    // tile (4, 1)'s diamond centre maps back to (4, 1), and so does a point near its left corner
    puti[0, assets::isle_iso_x[4, 1]];
    puti[1, assets::isle_iso_y[4, 1]];
    puti[2, assets::isle_iso_tile_x[assets::isle_iso_x[4, 1], assets::isle_iso_y[4, 1] + 8]];
    puti[3, assets::isle_iso_tile_y[assets::isle_iso_x[4, 1], assets::isle_iso_y[4, 1] + 8]];
    puti[4, assets::isle_iso_tile_x[assets::isle_iso_x[4, 1] - 14, assets::isle_iso_y[4, 1] + 8]];
    puti[5, assets::isle_iso_tile_y[assets::isle_iso_x[4, 1] - 14, assets::isle_iso_y[4, 1] + 8]];
    puti[6, assets::isle_iso_tile_x[assets::isle_iso_x[0, 3], assets::isle_iso_y[0, 3] + 2]];
    puti[7, assets::isle_iso_tile_y[assets::isle_iso_x[0, 3], assets::isle_iso_y[0, 3] + 2]];
    // the metatile under a tile's centre carries its collision: water at (3, 2), a tree at (2, 3), grass at (0, 0)
    put[8, map::collision_at[m, 0, assets::isle_iso_x[3, 2], assets::isle_iso_y[3, 2] + 8] as u32];
    put[9, map::collision_at[m, 1, assets::isle_iso_x[2, 3], assets::isle_iso_y[2, 3] + 8] as u32];
    put[10, map::collision_at[m, 0, assets::isle_iso_x[0, 0], assets::isle_iso_y[0, 0] + 8] as u32];
    put[11, m.warp_count];
    expr w: warp_probe = warp_probe[];
    all_done[];
""".replace("    expr w: warp_probe = warp_probe[];\n", "") + hang())


def check_iso(dump, out):
    hw = verify.Hw(dump)
    res = struct.unpack_from("<12i", hw.ewram, 0)
    bad = 0

    def check(name, got, want):
        nonlocal bad
        if got != want:
            print("FAIL %s: got %r, want %r" % (name, got, want))
            bad += 1
    tw, th, dy = 32, 16, 16                    # the trees are 32 tall: 16 above the grid
    top = lambda tx, ty: ((tx - ty) * tw // 2 + ISO_H * tw // 2, (tx + ty) * th // 2 + dy)
    X, Y = top(4, 1)
    check("tile x of a centre", res[0:2], (X, Y))
    check("centre -> tile", (res[2], res[3]), (4, 1))
    check("near the left corner -> same tile", (res[4], res[5]), (4, 1))
    X0, Y0 = top(0, 3)
    check("near a top vertex -> same tile", (res[6], res[7]), (0, 3))
    check("water collides", res[8], 2)
    check("tree collides", res[9], 1)
    check("grass does not", res[10], 0)
    check("warp event", res[11], 1)
    # the Ground layer's plane, independent of the packer's renderer: every tile's diamond centre
    # shows that tile's colour (layer 0 -> background 1)
    plane = hw.bg(1)
    gids = json.load(open(os.path.join(out, "maps", "iso.tmj")))["layers"][0]["data"]
    for ty in range(ISO_H):
        for tx in range(ISO_W):
            x, y = top(tx, ty)
            want = ISO_COLOURS[gids[ty * ISO_W + tx] - 1]
            got = plane.get(x, y + th // 2)
            if got != rgb555(*want):
                print("FAIL tile (%d,%d) centre is %s, want %s" % (tx, ty, got, rgb555(*want)))
                bad += 1
    bad += verify.check_map(hw, os.path.join(out, "maps", "iso.tmj"), ["Ground", "Trees"], [1, 0], 0, 0)
    return bad


# ─────────────────────────────── tile animation ──────────────────────────

ANIM_T = 47


def anim(out):
    os.makedirs(os.path.join(out, "art"), exist_ok=True)
    os.makedirs(os.path.join(out, "maps"), exist_ok=True)

    def tile(i):
        def f(x, y):
            if i == 0:
                return (60, 160, 60, 255) if (x + y) % 5 else (40, 120, 40, 255)
            return ((30 + 40 * i, 80 + 20 * i, 220, 255) if (x + 3 * i + y // 2) % 6 < 3 else (20, 50 + 30 * i, 140 + 20 * i, 255))
        return f
    tk.write_png(os.path.join(out, "art", "tiles.png"), 64, 16, lambda x, y: tile(x // 16)(x % 16, y))
    # tile id 1 is water, an animation through tiles 1, 2, 3 (100 ms each): a 4-tile row is 64 wide
    tk.write_png(os.path.join(out, "art", "tiles.png"), 64, 16, lambda x, y: tile(x // 16)(x % 16, y))
    ts = {"firstgid": 1, "name": "t", "image": "../art/tiles.png", "imagewidth": 64, "imageheight": 16, "tilewidth": 16,
          "tileheight": 16, "columns": 4, "tilecount": 4,
          "tiles": [{"id": 1, "animation": [{"tileid": 1, "duration": 100}, {"tileid": 2, "duration": 100}, {"tileid": 3, "duration": 100}]}]}
    W, H = 8, 4
    data = [1] * (W * H)
    for (x, y) in ((2, 1), (3, 1), (3, 2), (5, 2)):
        data[y * W + x] = 2
    tk.write_tmj(os.path.join(out, "maps", "anim.tmj"), W, H, 16, 16, ts,
                 [{"type": "tilelayer", "name": "Ground", "width": W, "height": H, "data": data}])
    write(os.path.join(out, "assets.toml"), '[[map]]\nname = "pond"\nsource = "maps/anim.tmj"\n')
    write(os.path.join(out, "main.sig"), """use[gba::video];
use[gba::map];
use[gba::camera];
use[assets];

func all_done[] {
    video::wait_vblank[];
}

func main[] {
    video::mode0[1];
    assets::load_all[];
    expr m: map::game_map = assets::pond_open[];
    map::load[m];
    mut cam: camera::camera = camera::new[0, 0, 240, 160, map::pixels_wide[m], map::pixels_high[m]];
    map::stream[m, cam];
    map::apply_scroll[m, cam];
    assets::pond_animate[%d];
    assets::pond_animate[%d];        // calling it again changes nothing
    all_done[];
""" % (ANIM_T, ANIM_T) + hang())


def check_anim(dump, out):
    hw = verify.Hw(dump)
    rep = json.load(open(os.path.join(out, "assets.json")))
    bad = 0
    n = rep["resources"]["pond"]["animated_tiles"]
    if n != 1:
        print("FAIL animated tiles: %d" % n)
        bad += 1
    # 100 ms = 6 ticks a frame, 18 in all: tick 47 is 11 into the cycle: the second frame (tile 2)
    pos = ANIM_T % 18
    frame = pos // 6
    tile_id = 1 + frame
    bad += verify.check_map(hw, os.path.join(out, "maps", "anim.tmj"), ["Ground"], [0], 0, 0, frames={2: tile_id})
    return bad


# ───────────────────── dynamic placement of maps and palettes ─────────────────────

def dyn(out):
    os.makedirs(os.path.join(out, "art"), exist_ok=True)
    os.makedirs(os.path.join(out, "maps"), exist_ok=True)

    def rich(hue, n):
        cols = [((60 + i * 37 + hue) % 256, (200 - i * 21 + hue) % 256, (30 + i * 47) % 256) for i in range(n)]
        return lambda x, y: None if (x + y) % 9 == 0 else cols[(x * 3 + y * 5 + (x // 8)) % n] + (255,)
    fb, db, sp = rich(10, 11), rich(130, 12), rich(70, 8)
    tk.write_png(os.path.join(out, "art", "fixbg.png"), 32, 32, lambda x, y: fb(x, y))
    tk.write_png(os.path.join(out, "art", "dynbg.png"), 32, 32, lambda x, y: db(x, y))
    tk.write_png(os.path.join(out, "art", "spr.png"), 16, 16, lambda x, y: sp(x, y))
    fr = rich(200, 10)
    tk.write_ase(os.path.join(out, "art", "frame.aseprite"), 24, 24, [lambda x, y: fr(x, y)], [100],
                 slices=[("w", 0, 0, 24, 24, None, (8, 8, 8, 8))])
    mt = rich(33, 14)
    tk.write_png(os.path.join(out, "maps", "tiles.png"), 32, 16, lambda x, y: mt(x + (0 if x < 16 else 5), y))
    ts = {"firstgid": 1, "name": "t", "image": "tiles.png", "imagewidth": 32, "imageheight": 16, "tilewidth": 16,
          "tileheight": 16, "columns": 2, "tilecount": 2}
    tk.write_tmj(os.path.join(out, "maps", "m.tmj"), 6, 4, 16, 16, ts,
                 [{"type": "tilelayer", "name": "L", "width": 6, "height": 4, "data": [1 + ((x + y) % 2) for y in range(4) for x in range(6)]}])
    write(os.path.join(out, "assets.toml"), """[[background]]
name = "fixbg"
source = "art/fixbg.png"

[[background]]
name = "dynbg"
source = "art/dynbg.png"
dynamic = true
dynamic_palette = true

[[sprite]]
name = "spr"
source = "art/spr.png"
dynamic_palette = true

[[panel]]
name = "frame"
source = "art/frame.aseprite"
slice = "w"
dynamic_palette = true

[[map]]
name = "town"
source = "maps/m.tmj"
dynamic = true
dynamic_palette = true
""")
    write(os.path.join(out, "main.sig"), """use[gba::regs];
use[gba::video];
use[gba::tile];
use[gba::sprite];
use[gba::map];
use[gba::camera];
use[gba::vram];
use[assets];

const RES: u32 = 33554432;

func put[i: u32, v: u32] {
    regs::write32[RES + i * 4, v];
}

func all_done[] {
    put[39, 1];
}

func main[] {
    video::mode0[15];
    video::objects[true];
    assets::load_all[];                 // claims the static art, loads fixbg
    assets::fixbg_show[3, 3];
    put[0, vram::pal_bits[false]];      // background banks taken so far (the static art's)

    // everything dynamic: banks, character blocks, screen blocks come from the allocators
    expr ok_a: bool = assets::dynbg_load[];
    assets::dynbg_show[2, 2];
    put[1, ok_a as u32];
    put[2, assets::dynbg_char_block];
    put[3, assets::dynbg_screen_block];
    put[4, vram::pal_bits[false]];
    expr ok_s: bool = assets::spr_palette_load[];
    sprite::hide_all[];
    assets::spr_place[0, 100, 20, 0];
    put[5, ok_s as u32];
    put[6, vram::pal_bits[true]];
    expr ok_m: bool = assets::town_open[];
    put[7, ok_m as u32];
    map::load[assets::town_map];
    mut cam: camera::camera = camera::new[0, 0, 240, 160, map::pixels_wide[assets::town_map], map::pixels_high[assets::town_map]];
    map::stream[assets::town_map, cam];
    map::apply_scroll[assets::town_map, cam];
    put[8, assets::town_char_block];
    put[9, vram::pal_bits[false]];
    expr ok_p: bool = assets::frame_load[];
    put[10, ok_p as u32];
    tile::configure[1, 1, assets::FRAME_CHAR_BLOCK, 29, tile::SIZE_32X32, tile::BPP_4];
    assets::frame_draw[tile::screen_block[29], 32, 32, 4, 3, 6, 5];

    // out of palette banks: a load fails and gives back what it took
    assets::dynbg_free[];
    mut hog: u32 = 0;
    limit[1 == 1] {
        if[vram::alloc_pal_bg[] < 0] {
            break;
        };
        set hog = hog + 1;
    };
    expr again: bool = assets::dynbg_load[];
    put[11, again as u32];                  // no bank, no room: false
    put[12, vram::pal_bits[false]];         // all taken (by the hog), nothing leaked by the failed load
    put[13, hog];
    limit[b = 0][b < 16][b += 1] {
        vram::free_pal_bg[b as u32];
    };
    put[14, vram::pal_bits[false]];
    all_done[];
""" + hang())


def check_dyn(dump, out):
    hw = verify.Hw(dump)
    rep = json.load(open(os.path.join(out, "assets.json")))
    res = struct.unpack_from("<16I", hw.ewram, 0)
    bad = 0

    def check(name, got, want):
        nonlocal bad
        if got != want:
            print("FAIL %s: got %r, want %r" % (name, got, want))
            bad += 1
    static_banks = sum(1 << int(b) for b in rep["palettes"]["bg"]["banks"])
    check("static banks claimed", res[0], static_banks)
    check("dynbg loaded", res[1], 1)
    check("the dynamic art's banks are new ones", (res[4] & static_banks) == static_banks and res[4] != static_banks, True)
    check("dynamic sprite bank taken", (res[5], res[6] != 0), (1, True))
    check("dynamic map opened", res[7], 1)
    check("panel loaded", res[10], 1)
    check("loading with no bank free fails", res[11], 0)
    check("a failed load leaks nothing", res[12], 0xFFFF)
    check("banks given back", res[14], 0)
    # the pictures: planes read through whatever banks the allocators chose
    # (bg 3 fixbg static, bg 2 dynbg dynamic, bg 0/1 the map's layer; the panel was drawn into dynbg's map)
    plane3 = hw.bg(3)
    src = png.load(os.path.join(out, "art", "fixbg.png"))
    bad += verify.diff(plane3.crop(0, 0, 32, 32), src, "static background")
    plane2 = hw.bg(2)
    src = png.load(os.path.join(out, "art", "dynbg.png"))
    bad += verify.diff(plane2.crop(0, 0, 32, 32), src, "dynamic background")
    bad += verify.check_map(hw, os.path.join(out, "maps", "m.tmj"), ["L"], [0], 0, 0)
    spr = hw.sprite(0)
    bad += verify.diff(spr, png.load(os.path.join(out, "art", "spr.png")), "dynamic palette sprite")
    # the panel (drawn through a remapped palette): corners as is, edges and centre repeated
    pic = aseprite.load(os.path.join(out, "art", "frame.aseprite")).frames[0]
    want = Image(48, 40)
    for j in range(5):
        for i in range(6):
            sx = i if i < 1 else (3 - (6 - i)) if i >= 5 else 1
            sy = j if j < 1 else (3 - (5 - j)) if j >= 4 else 1
            want.blit(pic.crop(sx * 8, sy * 8, 8, 8), i * 8, j * 8)
    bad += verify.diff(hw.bg(1).crop(32, 24, 48, 40), want, "dynamic palette panel")
    return bad


# ───────────────────── 8-bit art on dynamic palettes ─────────────────────

def dyn8(out):
    os.makedirs(os.path.join(out, "art"), exist_ok=True)

    def many(hue, n):
        cols = [((30 + i * 37 + hue) % 256, (220 - i * 29 + hue * 2) % 256, (60 + i * 53) % 256) for i in range(n)]
        return lambda x, y: None if (x + y) % 11 == 0 else cols[(x * 7 + y * 3 + (x // 8) * 5) % n] + (255,)
    fb, d8, sp = many(5, 9), many(90, 160), many(40, 90)
    tk.write_png(os.path.join(out, "art", "fixbg.png"), 32, 32, lambda x, y: fb(x, y))
    tk.write_png(os.path.join(out, "art", "d8bg.png"), 64, 32, lambda x, y: d8(x, y))
    tk.write_png(os.path.join(out, "art", "d8spr.png"), 16, 16, lambda x, y: sp(x, y))
    write(os.path.join(out, "assets.toml"), """[[background]]
name = "fixbg"
source = "art/fixbg.png"

[[background]]
name = "d8bg"
source = "art/d8bg.png"
bpp = 8
dynamic_palette = true

[[sprite]]
name = "d8spr"
source = "art/d8spr.png"
bpp = 8
dynamic_palette = true
""")
    write(os.path.join(out, "main.sig"), """use[gba::regs];
use[gba::video];
use[gba::tile];
use[gba::sprite];
use[gba::vram];
use[assets];

const RES: u32 = 33554432;

func put[i: u32, v: u32] {
    regs::write32[RES + i * 4, v];
}

func all_done[] {
    put[39, 1];
}

func main[] {
    video::mode0[12];
    video::objects[true];
    assets::load_all[];
    assets::fixbg_show[3, 3];
    expr a: bool = assets::d8bg_load[];
    assets::d8bg_show[2, 2];
    put[0, a as u32];
    put[1, vram::pal_bits[false]];
    expr b: bool = assets::d8spr_load[];
    sprite::hide_all[];
    assets::d8spr_place[0, 100, 20, 0];
    put[2, b as u32];
    put[3, vram::pal_bits[true]];
    // no palette banks left: the load fails and takes nothing
    assets::d8bg_free[];
    mut hog: u32 = 0;
    limit[1 == 1] {
        if[vram::alloc_pal_bg[] < 0] {
            break;
        };
        set hog = hog + 1;
    };
    expr again: bool = assets::d8bg_load[];
    put[4, again as u32];
    put[5, vram::pal_bits[false]];
    limit[k = 1][k < 16][k += 1] {            // the hog's banks; bank 0 is the static art's
        vram::free_pal_bg[k as u32];
    };
    put[6, vram::pal_bits[false]];
    expr back: bool = assets::d8bg_load[];
    assets::d8bg_show[2, 2];
    put[7, back as u32];
    all_done[];
""" + hang())


def check_dyn8(dump, out):
    hw = verify.Hw(dump)
    res = struct.unpack_from("<8I", hw.ewram, 0)
    bad = 0

    def check(name, got, want):
        nonlocal bad
        if got != want:
            print("FAIL %s: got %r, want %r" % (name, got, want))
            bad += 1
    check("8-bit background loaded", res[0], 1)
    check("it took banks (more than one) besides the static art's", bin(res[1]).count("1") > 2, True)
    check("8-bit sprite loaded", res[2], 1)
    check("sprite banks taken", res[3] != 0, True)
    check("no banks: the load fails", res[4], 0)
    check("... and a failed load leaves the pool full, not fuller", res[5], 0xFFFF)
    check("banks freed (the static art keeps bank 0)", res[6], 1)
    check("loads again once there is room", res[7], 1)
    bad += verify.diff(hw.bg(3).crop(0, 0, 32, 32), png.load(os.path.join(out, "art", "fixbg.png")), "static 4-bit background")
    bad += verify.diff(hw.bg(2).crop(0, 0, 64, 32), png.load(os.path.join(out, "art", "d8bg.png")), "8-bit dynamic palette background")
    return bad


# ─────────────────────────── hexagonal and staggered maps ───────────────────────────

HEX_COLOURS = [(60, 170, 60), (210, 190, 120), (50, 100, 220), (140, 70, 150)]
HEX_KINDS = {
    "hexy": dict(orientation="hexagonal", axis="y", index="odd", tw=32, th=32, side=16),
    "hexx": dict(orientation="hexagonal", axis="x", index="even", tw=32, th=28, side=16),
    "stag": dict(orientation="staggered", axis="y", index="odd", tw=32, th=16, side=0),
}
HEX_W, HEX_H = 7, 6


def _inside(poly, x, y):
    c = False
    j = len(poly) - 1
    for i in range(len(poly)):
        xi, yi = poly[i]
        xj, yj = poly[j]
        if (yi > y) != (yj > y) and x < (xj - xi) * (y - yi) / float(yj - yi) + xi:
            c = not c
        j = i
    return c


def hex_poly(k):
    tw, th, s = k["tw"], k["th"], k["side"]
    if k["orientation"] == "staggered":
        return [(tw / 2.0, 0), (tw, th / 2.0), (tw / 2.0, th), (0, th / 2.0)]
    if k["axis"] == "y":
        return [(tw / 2.0, 0), (tw, (th - s) / 2.0), (tw, (th - s) / 2.0 + s), (tw / 2.0, th), (0, (th - s) / 2.0 + s), (0, (th - s) / 2.0)]
    return [((tw - s) / 2.0, 0), ((tw + s) / 2.0, 0), (tw, th / 2.0), ((tw + s) / 2.0, th), ((tw - s) / 2.0, th), (0, th / 2.0)]


def hexmap(kind):
    k = HEX_KINDS[kind]

    def make(out):
        os.makedirs(os.path.join(out, "art"), exist_ok=True)
        os.makedirs(os.path.join(out, "maps"), exist_ok=True)
        tw, th = k["tw"], k["th"]
        poly = hex_poly(k)

        def tile(i):
            return lambda x, y: HEX_COLOURS[i] + (255,) if _inside(poly, x + 0.5, y + 0.5) else None
        tk.write_png(os.path.join(out, "art", "t.png"), tw * 4, th, lambda x, y: tile(x // tw)(x % tw, y))
        ts = {"firstgid": 1, "name": "t", "image": "../art/t.png", "imagewidth": tw * 4, "imageheight": th, "tilewidth": tw,
              "tileheight": th, "columns": 4, "tilecount": 4,
              "tiles": [{"id": 2, "properties": [{"name": "collision", "type": "int", "value": 2}]}]}
        data = [1 + ((x * 3 + y * 5 + (x ^ y)) % 4) for y in range(HEX_H) for x in range(HEX_W)]
        d = {"type": "map", "orientation": k["orientation"], "width": HEX_W, "height": HEX_H, "tilewidth": tw,
             "tileheight": th, "infinite": False, "staggeraxis": k["axis"], "staggerindex": k["index"],
             "tilesets": [ts], "layers": [{"type": "tilelayer", "name": "Ground", "width": HEX_W, "height": HEX_H, "data": data}]}
        if k["orientation"] == "hexagonal":
            d["hexsidelength"] = k["side"]
        json.dump(d, open(os.path.join(out, "maps", "hm.tmj"), "w"))
        write(os.path.join(out, "assets.toml"), '[[map]]\nname = "hm"\nsource = "maps/hm.tmj"\n')
        pts = hex_samples(k)
        calls = "".join("    puti[%d, assets::hm_tile_at_x[%d, %d]];\n    puti[%d, assets::hm_tile_at_y[%d, %d]];\n"
                        % (2 * i, x, y, 2 * i + 1, x, y) for i, (x, y) in enumerate(pts))
        write(os.path.join(out, "main.sig"), """use[gba::regs];
use[gba::video];
use[gba::map];
use[gba::camera];
use[assets];

const RES: u32 = 33554432;

func puti[i: u32, v: i32] {
    regs::write32[RES + i * 4, ((v & 65535) as u32) | ((((v >> 16) & 65535) as u32) << 16)];
}

func all_done[] {
    regs::write32[RES + 4000, 1];
}

func main[] {
    video::mode0[1];
    assets::load_all[];
    expr m: map::game_map = assets::hm_open[];
    map::load[m];
    mut cam: camera::camera = camera::new[0, 0, 240, 160, map::pixels_wide[m], map::pixels_high[m]];
    map::stream[m, cam];
    map::apply_scroll[m, cam];
""" + calls + "    all_done[];\n" + hang())
    return make


def hex_geometry(k):
    tw, th, s = k["tw"], k["th"], k["side"]
    odd = k["index"] == "odd"
    shifted = lambda i: ((i & 1) == 1) == odd

    def box(tx, ty):
        if k["axis"] == "x":
            return tx * ((tw + s) // 2), ty * th + (th // 2 if shifted(tx) else 0)
        return tx * tw + (tw // 2 if shifted(ty) else 0), ty * ((th + s) // 2)
    return box


def hex_cost(k, px, py, tx, ty):
    box = hex_geometry(k)
    bx, by = box(tx, ty)
    dx, dy = px - (bx + k["tw"] // 2), py - (by + k["th"] // 2)
    return dx * dx + dy * dy if k["side"] > 0 else abs(dx) * k["th"] + abs(dy) * k["tw"]


def hex_samples(k, count=24):
    rnd = __import__("random").Random(11)
    W = HEX_W * k["tw"] + k["tw"]
    H = HEX_H * k["th"]
    pts = []
    while len(pts) < count:
        x, y = rnd.randrange(0, W - k["tw"]), rnd.randrange(0, H - k["th"])
        costs = sorted(hex_cost(k, x, y, tx, ty) for ty in range(-3, HEX_H + 4) for tx in range(-3, HEX_W + 4))
        if costs[0] != costs[1]:                    # skip points exactly between two tiles
            pts.append((x, y))
    return pts


def check_hex(kind):
    k = HEX_KINDS[kind]

    def check(dump, out):
        hw = verify.Hw(dump)
        res = struct.unpack_from("<48i", hw.ewram, 0)
        bad = 0
        box = hex_geometry(k)
        # the Ground plane, independent of the packer's renderer: every tile's centre has the tile's colour
        plane = hw.bg(0)
        data = json.load(open(os.path.join(out, "maps", "hm.tmj")))["layers"][0]["data"]
        for ty in range(HEX_H):
            for tx in range(HEX_W):
                bx, by = box(tx, ty)
                got = plane.get(bx + k["tw"] // 2, by + k["th"] // 2)
                want = rgb555(*HEX_COLOURS[data[ty * HEX_W + tx] - 1])
                if got != want:
                    print("FAIL tile (%d,%d) centre is %s, want %s" % (tx, ty, got, want))
                    bad += 1
        # the pixel -> tile functions against a brute-force search of every tile of the lattice (the
        # answer may lie outside the map: the game checks)
        for i, (x, y) in enumerate(hex_samples(k)):
            best = min(((hex_cost(k, x, y, tx, ty), tx, ty) for ty in range(-3, HEX_H + 4) for tx in range(-3, HEX_W + 4)))
            if (res[2 * i], res[2 * i + 1]) != (best[1], best[2]):
                print("FAIL pixel (%d,%d): got tile %s, want %s" % (x, y, (res[2 * i], res[2 * i + 1]), (best[1], best[2])))
                bad += 1
        bad += verify.check_map(hw, os.path.join(out, "maps", "hm.tmj"), ["Ground"], [0], 0, 0)
        return bad
    return check


# ───────────────────────── animated isometric tiles ─────────────────────────

ISOANIM_T = 55


def isoanim(out):
    os.makedirs(os.path.join(out, "art"), exist_ok=True)
    os.makedirs(os.path.join(out, "maps"), exist_ok=True)
    cols = [(60, 170, 60), (210, 190, 120), (40, 90, 200), (70, 130, 230), (110, 170, 250), (200, 60, 60), (240, 140, 60)]
    pics = [diamond(c) for c in cols]
    tk.write_png(os.path.join(out, "art", "t.png"), 32 * 7, 16, lambda x, y: pics[x // 32](x % 32, y))
    ts = {"firstgid": 1, "name": "t", "image": "../art/t.png", "imagewidth": 224, "imageheight": 16, "tilewidth": 32,
          "tileheight": 16, "columns": 7, "tilecount": 7,
          "tiles": [{"id": 2, "animation": [{"tileid": 2, "duration": 100}, {"tileid": 3, "duration": 100}, {"tileid": 4, "duration": 100}]},
                    {"id": 5, "animation": [{"tileid": 5, "duration": 100}, {"tileid": 6, "duration": 100}]}]}
    W, H = 6, 5
    data = [1 + ((x + y) % 2) for y in range(H) for x in range(W)]
    for (x, y) in ((1, 1), (2, 1), (2, 2), (4, 3)):
        data[y * W + x] = 3                      # animated: 3 frames of 6 ticks = 18
    for (x, y) in ((3, 1), (3, 2), (1, 3)):
        data[y * W + x] = 6                      # animated: 2 frames of 6 ticks = 12 (the two cycles share 36 ticks)
    json.dump({"type": "map", "orientation": "isometric", "width": W, "height": H, "tilewidth": 32, "tileheight": 16,
               "infinite": False, "tilesets": [ts],
               "layers": [{"type": "tilelayer", "name": "Ground", "width": W, "height": H, "data": data}]},
              open(os.path.join(out, "maps", "iso.tmj"), "w"))
    write(os.path.join(out, "assets.toml"), '[[map]]\nname = "pond"\nsource = "maps/iso.tmj"\n')
    write(os.path.join(out, "main.sig"), """use[gba::video];
use[gba::map];
use[gba::camera];
use[assets];

func all_done[] {
    video::wait_vblank[];
}

func main[] {
    video::mode0[1];
    assets::load_all[];
    expr m: map::game_map = assets::pond_open[];
    map::load[m];
    mut cam: camera::camera = camera::new[0, 0, 240, 160, map::pixels_wide[m], map::pixels_high[m]];
    map::stream[m, cam];
    map::apply_scroll[m, cam];
    assets::pond_animate[%d];
    all_done[];
""" % ISOANIM_T + hang())


def check_isoanim(dump, out):
    hw = verify.Hw(dump)
    rep = json.load(open(os.path.join(out, "assets.json")))
    bad = 0
    n = rep["resources"]["pond"]["animated_tiles"]
    print("  %d animated metatiles" % n)
    if n < 2:
        print("FAIL animated metatiles: %d" % n)
        bad += 1
    # tile 3 (id 2): frames 2, 3, 4 every 6 ticks; tile 6 (id 5): frames 5, 6 every 6 ticks
    pick = lambda frames, t: frames[(t % (6 * len(frames))) // 6]
    state = {3: pick([2, 3, 4], ISOANIM_T), 6: pick([5, 6], ISOANIM_T)}
    bad += verify.check_map(hw, os.path.join(out, "maps", "iso.tmj"), ["Ground"], [0], 0, 0, frames=state)
    return bad


# ───────────────────────────── sprite nine-patches ─────────────────────────────

def patch_pic(x, y):
    # one colour per 8x8 cell and a white mark in each cell's corner: 12 colours fit one sprite bank
    cx, cy = x // 8, y // 8
    if x % 8 == 0 and y % 8 == 0:
        return (255, 255, 255, 255)
    n = (cx * 3 + cy * 5) % 12
    return (40 + n * 17, 230 - n * 13, 60 + (n * 37) % 190, 255)


PATCH_DRAWS = [("a", 0, 8, 8, 10, 8), ("a", 1, 112, 8, 5, 3), ("b", 2, 8, 88, 9, 7), ("b", 3, 112, 96, 4, 3)]


def patches(out):
    os.makedirs(os.path.join(out, "art"), exist_ok=True)
    tk.write_ase(os.path.join(out, "art", "a.aseprite"), 24, 24, [patch_pic], [100],
                 slices=[("p", 0, 0, 24, 24, None, (8, 8, 8, 8))])
    tk.write_ase(os.path.join(out, "art", "b.aseprite"), 32, 32, [patch_pic], [100],
                 slices=[("p", 0, 0, 32, 32, None, (8, 8, 16, 16))])
    write(os.path.join(out, "assets.toml"),
          '[[patch]]\nname = "a"\nsource = "art/a.aseprite"\nslice = "p"\n\n[[patch]]\nname = "b"\nsource = "art/b.aseprite"\nslice = "p"\n')
    calls = []
    for i, (name, _k, x, y, w, h) in enumerate(PATCH_DRAWS):
        calls.append("    mut n%d: u32 = assets::%s_draw[first, %d, %d, %d, %d];\n    set first = first + n%d;\n    put[%d, n%d];\n"
                     % (i, name, x, y, w, h, i, i, i))
    write(os.path.join(out, "main.sig"), """use[gba::regs];
use[gba::video];
use[gba::sprite];
use[assets];

const RES: u32 = 33554432;

func put[i: u32, v: u32] {
    regs::write32[RES + i * 4, v];
}

func all_done[] {
    put[39, 1];
}

func main[] {
    video::mode0[0];
    video::objects[true];
    assets::load_all[];
    sprite::hide_all[];
    mut first: u32 = 0;
""" + "".join(calls) + """    put[10, first];
    put[11, assets::a_draw[first, 0, 0, 2, 2]];        // too small: nothing drawn
    all_done[];
""" + hang())


def check_patches(dump, out):
    hw = verify.Hw(dump)
    res = struct.unpack_from("<12I", hw.ewram, 0)
    bad = 0
    cells = {"a": (3, 3, 1, 1, 1), "b": (4, 4, 1, 1, 2)}                      # gw, gh, margins, middle period
    pics = {n: aseprite.load(os.path.join(out, "art", n + ".aseprite")).frames[0] for n in "ab"}
    want = Image(240, 160)
    naive = 0
    for (name, _k, x, y, w, h) in PATCH_DRAWS:
        gw, gh, lo, hi, mid = cells[name]
        pic = pics[name]
        naive += w * h
        for j in range(h):
            for i in range(w):
                sx = i if i < lo else gw - (w - i) if i >= w - hi else lo + (i - lo) % mid
                sy = j if j < lo else gh - (h - j) if j >= h - hi else lo + (j - lo) % mid
                want.blit(pic.crop(sx * 8, sy * 8, 8, 8), x + i * 8, y + j * 8)
    total = res[10]
    got = Image(240, 160)
    for k in range(total):
        a0, a1 = hw.u16(hw.oam, k * 8), hw.u16(hw.oam, k * 8 + 2)
        got.blit(hw.sprite(k), a1 & 511, a0 & 255)
    for k in range(total, 128):
        if hw.u16(hw.oam, k * 8) & 0x300 != 0x200:
            print("FAIL OAM %d is in use beyond the %d entries drawn" % (k, total))
            bad += 1
            break
    bad += verify.diff(got, want, "sprite panels")
    if res[11] != 0:
        print("FAIL a panel smaller than its margins drew %d entries" % res[11])
        bad += 1
    print("  %d OAM entries instead of %d cells" % (total, naive))
    # a middle of one cell is tiled with big shapes; a longer period is one object per cell
    if not (res[0] < 80 // 3 and res[1] < 15 // 1 and res[2] == 9 * 7 and res[3] == 4 * 3):
        print("FAIL object counts %s: expected few for the single-cell middle, one per cell otherwise" % (res[0:4],))
        bad += 1
    return bad


FIXTURES = {"patch": patches, "isoanim": isoanim, "hexy": hexmap("hexy"), "hexx": hexmap("hexx"), "stag": hexmap("stag"), "dyn8": dyn8, "panel": panel, "stream": stream, "iso": iso, "anim": anim, "dyn": dyn}
CHECKS = {"patch": check_patches, "isoanim": check_isoanim, "hexy": check_hex("hexy"), "hexx": check_hex("hexx"), "stag": check_hex("stag"), "dyn8": check_dyn8, "panel": check_panel, "stream": check_stream, "iso": check_iso, "anim": check_anim, "dyn": check_dyn}

if __name__ == "__main__":
    if sys.argv[1] == "--check":
        bad = CHECKS[sys.argv[2]](sys.argv[3], sys.argv[4])
        print("%s: %s" % (sys.argv[2], "FAILED (%d)" % bad if bad else "ok"))
        sys.exit(1 if bad else 0)
    for name, fn in FIXTURES.items():
        os.makedirs(os.path.join(sys.argv[1], name), exist_ok=True)
        fn(os.path.join(sys.argv[1], name))
