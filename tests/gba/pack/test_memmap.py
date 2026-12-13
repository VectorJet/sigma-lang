"""Tests for the shared GBA EWRAM ownership map (no emulator).

runtime/gba/ewram.json is the single source of truth for the runtime allocator,
gba-pack and the gba subsystem allocators.  Run with:
    python3 tests/gba/pack/test_memmap.py
"""
import json
import os
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..", "..", "..")
sys.path.insert(0, os.path.join(ROOT, "tools", "gba"))

sys.path.insert(0, HERE)
from pack.image import PackError                                                    # noqa: E402
from sigpack import run                                                             # noqa: E402  (tools/gba/pack/*.sigs)




def load_map():
    """(start, end, regions sorted by start), each region with its end."""
    with open(os.path.join(ROOT, "runtime", "gba", "ewram.json")) as f:
        spec = json.load(f)
    regions = sorted(({**r, "end": r["start"] + r["size"], "align": r.get("align", 1)}
                      for r in spec["regions"]), key=lambda r: r["start"])
    return spec["start"], spec["end"], regions


class MapTests(unittest.TestCase):
    def test_regions_cover_ewram_without_overlap(self):
        start, end, regions = load_map()
        self.assertEqual((start, end), (0x02000000, 0x02040000))
        self.assertEqual(regions[0]["start"], start)
        self.assertEqual(regions[-1]["end"], end)
        for a, b in zip(regions, regions[1:]):
            self.assertEqual(a["end"], b["start"], "%s and %s must be adjacent" % (a["name"], b["name"]))
            self.assertLessEqual(a["start"], a["end"])
        for r in regions:
            self.assertEqual(r["start"] % r["align"], 0)
            self.assertGreater(r["size"], 0)

    def test_expected_owners_are_present(self):
        _, _, regions = load_map()
        names = [r["name"] for r in regions]
        self.assertEqual(names, ["runtime", "assets", "audio_stream", "audio_mixer",
                                 "audio_sfx", "audio_music", "actors", "heap"])
        # every region names the code responsible for it, so a new subsystem cannot
        # quietly claim EWRAM without appearing in the map
        for r in regions:
            self.assertTrue(r["owner"], "region %s has no owner" % r["name"])

    def test_generated_views_are_current(self):
        proc = subprocess.run([os.path.join(ROOT, "build", "sigc"), "run", "tools/gba/gen_ewram.sigs", "--check"],
                              cwd=ROOT, capture_output=True, text=True)
        self.assertEqual(proc.returncode, 0, proc.stderr)

    def region(self, name):
        return next(r for r in load_map()[2] if r["name"] == name)

    def pack(self, window=None):
        """Pack one small data file, with [pack] ewram = window when given; the report."""
        with tempfile.TemporaryDirectory() as d:
            with open(os.path.join(d, "x.bin"), "wb") as f:
                f.write(bytes(16))
            pack = "[pack]\newram = [%d, %d]\n" % tuple(window) if window else ""
            with open(os.path.join(d, "m.toml"), "w") as f:
                f.write(pack + '[[data]]\nname = "x"\nsource = "x.bin"\n')
            return run(os.path.join(d, "m.toml"), os.path.join(d, "out"))[0]

    def test_asset_compiler_reads_the_same_map(self):
        # gba-pack's default grid buffer is the map's `assets` region
        assets = self.region("assets")
        self.assertEqual(self.pack()["ewram_window"], {"start": assets["start"], "bytes": assets["size"]})

    def test_explicit_window_must_stay_inside_assets(self):
        assets = self.region("assets")
        # a sub-window of the assets region is fine
        self.assertEqual(self.pack([assets["start"], 4096])["ewram_window"], {"start": assets["start"], "bytes": 4096})
        # the next region, or a window crossing the assets end, is refused
        for start, size in ((assets["end"], 4096), (assets["end"] - 2048, 4096),
                            (self.region("runtime")["start"], 4096),
                            (assets["start"], assets["size"] + 4)):
            with self.assertRaisesRegex(PackError, "EWRAM grid buffer"):
                self.pack([start, size])
        # unaligned or empty windows are refused too
        for start, size in ((assets["start"] + 1, 4), (assets["start"], 6), (assets["start"], 0)):
            with self.assertRaisesRegex(PackError, "EWRAM grid buffer"):
                self.pack([start, size])


if __name__ == "__main__":
    unittest.main()
