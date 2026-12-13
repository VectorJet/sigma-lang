#!/usr/bin/env python3
"""Check the memory dump of the gba::actor fixture (fixture_actor.py).

    check_actor.py DUMPDIR FIXTUREDIR
"""
import os
import struct
import sys

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(here, "..", "..", "..", "tools", "gba"))
from pack import png, verify   # noqa: E402


def simulate(frames, ticks, loop, speed, updates):
    """The clip scheduler of actor::animate, in Python: (sheet frame, finished)."""
    pos, left, done = 0, ticks[0] * 256, False
    for _ in range(updates):
        if done:
            continue
        left -= speed
        while left <= 0 and not done:
            if pos + 1 >= len(frames):
                if loop:
                    pos = 0
                else:
                    done = True
            else:
                pos += 1
            if not done:
                left += ticks[pos] * 256
    return frames[pos], done


def main(dump, fx):
    hw = verify.Hw(dump)
    res = struct.unpack_from("<48i", hw.ewram, 0)
    bad = 0

    def check(name, got, want):
        nonlocal bad
        if got != want:
            print("FAIL %s: got %r, want %r" % (name, got, want))
            bad += 1

    check("finished", res[39], 1)
    check("sheet handles", res[1:4], (0, 1, 2))
    check("a sheet loaded twice is one sheet", res[16], 0)
    check("actor handles", res[4:13], tuple(range(9)))
    check("entity lookup", res[13], 4)
    check("actors run out at 128", (res[14], res[15]), (119, 128))
    check("despawned ones are gone", res[17], 9)
    # video memory: hero first (tiles 0..15, bank 0), blob next (tiles 16..23, bank 1), the streamed
    # boss has no resident tiles but a bank; unloading the blob sheet frees both, loading it again
    # takes the same tile and bank
    check("tiles and banks", (res[22], res[18], res[20], res[19], res[21]), (0, 16, 0, 1, 2))
    check("slot freed on the last unload", res[23], 0)
    check("reloaded sheet reuses its tiles and bank", (res[24], res[25]), (16, 1))
    check("respawned handles", res[26:29], (1, 6, 7))
    check("OAM untouched until commit", res[30], 512)
    check("OAM written by commit", res[31] != 512, True)
    check("a clip that ends", res[32], 1)
    check("a looping clip never ends", res[33], 0)
    check("hit box overlaps a rectangle", res[34], 1)
    check("hit box misses a far rectangle", res[35], 0)
    check("a mirrored actor's box is mirrored", (res[36], res[37]), (0, 1))
    check("two boxes apart do not touch", res[38], 0)
    check("a box touches itself", res[42], 1)
    # a1b ended at x 335, a0 stayed at 300: still apart
    check("... and are still apart after the move", res[41], 0)
    # Depth 0 actors were deliberately moved out of handle order. In Y-sort
    # mode, the lower on-screen actor must occupy the earlier OAM entry.
    check("Y sort orders lower actors in front", tuple(v & 255 for v in res[43:47]), (130, 80, 30, 4))

    hero = png.load(os.path.join(fx, "art", "hero.png"))
    blob = png.load(os.path.join(fx, "art", "blob.png"))
    boss = png.load(os.path.join(fx, "art", "boss.png"))
    N = 25
    t = lambda ms: max(1, round(ms * 60 / 1000))
    walk, _ = simulate([0, 1, 2, 3], [t(100)] * 4, True, 256, N)
    once, done = simulate([1, 2, 3], [t(50)] * 3, False, 256, N)
    half, _ = simulate([0, 1], [t(100)] * 2, True, 128, N)
    pulse, _ = simulate([0, 1, 2], [t(100)] * 3, True, 256, N)
    check("once clip finished in the model", done, True)
    # (actor, image, screen x, screen y, hflip, hardware priority, bank)
    shown = [
        (4, hero.crop(0, 0, 16, 16), 80, 130, 0, 0, 0),                 # Y sort: entity anchor at (280,180)
        (5, hero.crop(once * 16, 0, 16, 16), 120, 80, 0, 0, 0),
        (1, blob.crop(0, 0, 16, 16), 40, 30, 0, 0, 1),                  # depth 0, moved into Y-sort order
        (7, blob.crop(0, 0, 16, 16), 160, 4, 0, 0, 1),                  # screen space
        (6, blob.crop(half * 16, 0, 16, 16).hflipped(), 50, 70, 1, 1, 1),    # depth 1
        (0, hero.crop(walk * 16, 0, 16, 16), 100, 50, 0, 0, 0),         # depth 2
        (2, boss.crop(pulse * 64, 0, 64, 64), 10, 10, 0, 0, 2),         # depth 3, streamed
    ]
    for k, (a, img, sx, sy, hf, prio, bank) in enumerate(shown):
        a0, a1, a2 = (hw.u16(hw.oam, k * 8 + o) for o in (0, 2, 4))
        check("actor %d (OAM %d) position" % (a, k), (a1 & 511, a0 & 255), (sx, sy))
        check("actor %d flip, priority, bank" % a, ((a1 >> 12) & 1, (a2 >> 10) & 3, a2 >> 12), (hf, prio, bank))
        want = img.hflipped() if False else img
        got = hw.sprite(k)
        if hf:                                   # the OAM flips at draw time; the tiles hold the unflipped frame
            got = got.hflipped()
        bad += verify.diff(got, want, "actor %d (OAM %d) picture" % (a, k))
    for k in range(len(shown), 128):
        a0 = hw.u16(hw.oam, k * 8)
        if a0 & 0x300 != 0x200:
            print("FAIL OAM %d is not hidden (attr0 %#x)" % (k, a0))
            bad += 1
            break
    print("actor: %s" % ("FAILED (%d)" % bad if bad else "ok"))
    return 1 if bad else 0


sys.exit(main(sys.argv[1], sys.argv[2]))
