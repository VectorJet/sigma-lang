"""python3 -m pack.verify_cli DUMPDIR : check the Packdemo ROM's memory against its source art."""
import os
import struct
import sys

from . import aseprite, verify


def main(argv):
    dump, art = argv[1], argv[2]
    hw = verify.Hw(dump)
    gx, gy, bumps = struct.unpack_from("<iiI", hw.ewram, 4)
    cam_x = max(0, min(gx + 8 - 120, 640 - 240))
    cam_y = max(0, min(gy + 8 - 80, 480 - 160))
    print("hero at (%d,%d), camera (%d,%d), %d bumps" % (gx, gy, cam_x, cam_y, bumps))
    bad = 0
    bad += verify.check_background(hw, 2, os.path.join(art, "art/sky.png"))
    # the hero is an actor: OAM entry 0, at its world position minus the camera, showing one of the walk frames
    a0, a1 = hw.u16(hw.oam, 0), hw.u16(hw.oam, 2)
    if ((a1 & 511), (a0 & 255)) != (gx - cam_x, gy - cam_y):
        print("  hero is drawn at (%d,%d), expected (%d,%d)" % (a1 & 511, a0 & 255, gx - cam_x, gy - cam_y))
        bad += 1
    shown = hw.sprite(0)
    frames = aseprite.load(os.path.join(art, "art/hero.aseprite")).frames
    if not any(shown.px == f.px for f in frames):
        print("  hero sprite matches none of the walk frames")
        bad += 1
    bad += verify.check_map(hw, os.path.join(art, "maps/town.tmj"), ["Ground", "Objects"], [1, 0], cam_x, cam_y)
    print("mismatching pixels: %d" % bad)
    return 1 if bad else 0


sys.exit(main(sys.argv))
