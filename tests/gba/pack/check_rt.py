#!/usr/bin/env python3
"""Check the memory dump of the `rt` fixture ROM (see fixture_feat.py).

    check_rt.py DUMPDIR FIXTUREDIR
"""
import json
import os
import re
import struct
import sys

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(here, "..", "..", "..", "tools", "gba"))
from pack import adpcm, png, verify   # noqa: E402


def first_fit(used, size, count, align):
    at = 0
    while at + count <= size:
        hit = next((i for i in range(at, at + count) if i in used), None)
        if hit is None:
            return at
        at = ((hit + align) // align) * align
    return -1


def main(dump, fx):
    hw = verify.Hw(dump)
    rep = json.load(open(os.path.join(fx, "assets.json")))
    sig = open(os.path.join(fx, "assets.sig")).read()
    blob = open(os.path.join(fx, "assets.bin"), "rb").read()
    res = struct.unpack_from("<16I", hw.ewram, 0)
    bad = 0

    def check(name, got, want):
        nonlocal bad
        if got != want:
            print("FAIL %s: got %r, want %r" % (name, got, want))
            bad += 1

    check("program finished", res[0], 1)

    # static claims, as the packer reported them
    bg_used = set()
    for o in rep["bg_vram"]:
        bg_used |= set(range(o["byte_offset"] // 32, (o["byte_offset"] + o["bytes"]) // 32))
    obj_used = set()
    for o in rep["obj_tiles"]:
        obj_used |= set(range(o["first_tile"], o["first_tile"] + o["tiles"]))

    # dynamic sprite: first fit after the static one; same slot after free; exhaustion count
    need = (rep["resources"]["dyn"]["unique_frames"]) * 4
    base = first_fit(obj_used, 1024, need, 1)
    check("dyn_load ok", res[1], 1)
    check("dyn base", res[2], base)
    check("dyn base after free/reload", res[6], base)
    used = obj_used | set(range(base, base + need))
    n = 0
    while True:
        at = first_fit(used, 1024, 16, 1)
        if at < 0:
            break
        used |= set(range(at, at + 16))
        n += 1
    check("allocations until full", res[7], n)
    want = png.load(os.path.join(fx, "art", "dyn.png")).crop(16, 0, 16, 16)
    bad += verify.diff(hw.sprite(0), want, "dynamic sprite frame 1")

    # dynamic background: a character block and screen blocks nobody else uses
    tslots = rep["resources"]["dynbg"]["unique_tiles"]
    t = first_fit(bg_used, 2048, tslots, 512)
    m = first_fit(bg_used | set(range(t, t + tslots)), 2048, 128, 64)
    check("dynbg_load ok", res[3], 1)
    check("dynbg char block", res[4], t // 512)
    check("dynbg screen block", res[5], m // 64)
    plane = hw.plane(res[4], 0, res[5], 1)           # 4-bit, 64x32
    bad += verify.check_background(hw, 0, os.path.join(fx, "art", "dynbg.png"), plane)

    # Huffman: the BIOS unpacked what the packer packed
    hb = rep["resources"]["huff"]["blobs"]["huff"]
    check("huffman method", hb["method"], "huffman")
    want = open(os.path.join(fx, "art", "huff.bin"), "rb").read()
    check("huffman data", bytes(hw.ewram[0x4000:0x4000 + len(want)]) == want, True)

    # ADPCM: the Sigma decoder equals the reference decoder
    buf = int(re.search(r"const TONE_BUFFER: u32 = (\d+);", sig).group(1))
    samples = rep["resources"]["tone"]["samples"]
    off = rep["resources"]["tone"]["blobs"]["tone_pcm"]["offset"]
    ref = adpcm.decode(blob[off:], samples)
    got = list(hw.ewram[buf - 0x02000000:buf - 0x02000000 + samples])
    check("adpcm decode", got == [v & 255 for v in ref], True)
    if got != [v & 255 for v in ref]:
        i = next(i for i, (a, b) in enumerate(zip(got, ref)) if a != b & 255)
        print("  first difference at sample %d: %d vs %d" % (i, got[i], ref[i] & 255))
        bad += 1

    # infinite map with an image-collection tileset, compressed grids
    check("map warps", res[8], 1)
    bad += verify.check_map(hw, os.path.join(fx, "maps", "inf.tmj"), ["Ground", "Objects"], [1, 0], 0, 0)

    # an Aseprite tilemap background
    bad += verify.check_background(hw, 2, os.path.join(fx, "art", "tm.aseprite"))

    # a sound with a length stops by itself (4096 samples at 16384 Hz = 15 frames)
    if not 12 <= res[9] <= 22:
        print("FAIL sound stopped at frame %d, expected about 15" % res[9])
        bad += 1
    check("dma 1 stopped", res[10] & 0x8000, 0)
    print("rt: %s" % ("FAILED (%d)" % bad if bad else "ok"))
    return 1 if bad else 0


sys.exit(main(sys.argv[1], sys.argv[2]))
