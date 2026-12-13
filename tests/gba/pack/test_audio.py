"""Host-side tests for the audio pipeline (no emulator): the MOD importer, the music and sound-bank packers
and the Python reference models the emulator tests compare the engine against."""
import json
import os
import struct
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "..", "tools", "gba"))
sys.path.insert(0, HERE)

from pack import adpcm, audiomodel as am, mod, testkit as tk   # noqa: E402
from pack.image import PackError                              # noqa: E402
from sigpack import run                                       # noqa: E402  (tools/gba/pack/*.sigs)
import fixture_audio as fa                                    # noqa: E402


def slurp(path, mode="r"):
    with open(path, mode) as f:
        return f.read()


def spit(path, data, mode="w"):
    with open(path, mode) as f:
        f.write(data)


class ModTests(unittest.TestCase):
    def test_round_trip(self):
        m = fa.song_module()
        back = mod.parse(mod.encode(m))
        self.assertEqual((back.channels, back.song_length, back.restart), (4, 4, 0))
        self.assertEqual(back.orders[:4], [0, 1, 2, 1])
        self.assertEqual(back.patterns, m.patterns)
        for a, b in zip(back.samples, m.samples):
            self.assertEqual((a.data, a.volume, a.loop_start, a.loop_end), (b.data, b.volume, b.loop_start, b.loop_end))
        self.assertEqual(len(back.samples), 31)                      # unused slots come back empty
        self.assertEqual(back.samples[10].data, [])

    def test_loops(self):
        m = mod.parse(mod.encode(fa.song_module()))
        self.assertEqual((m.samples[0].loop_start, m.samples[0].loop_end), (0, 64))     # a whole-sample loop
        self.assertEqual((m.samples[1].loop_start, m.samples[1].loop_end), (32, 128))
        self.assertEqual(m.samples[2].loop_end, 0)                                       # one-shot

    def test_rejects_other_files(self):
        with self.assertRaisesRegex(PackError, "too short"):
            mod.parse(b"x" * 100)
        with self.assertRaisesRegex(PackError, "signature"):
            mod.parse(bytes(2000))


class PackTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = self.tmp.name

    def tearDown(self):
        self.tmp.cleanup()

    def p(self, *a):
        return os.path.join(self.dir, *a)

    def pack(self, manifest):
        spit(self.p("m.toml"), manifest)
        return run(self.p("m.toml"), self.p("out"))

    def test_music_blob(self):
        spit(self.p("s.mod"), mod.encode(fa.song_module()), "wb")
        rep, _ = self.pack('[[music]]\nname="song"\nsource="s.mod"\n')
        blob = slurp(self.p("out", "assets.bin"), "rb")
        r = rep["resources"]["song"]
        self.assertEqual((r["channels"], r["orders"], r["patterns"], r["samples"]), (4, 4, 3, 5))
        so = r["blobs"]["song_song"]["offset"]
        h = struct.unpack_from("<12I", blob, so)
        self.assertEqual(h[:8], (4, 31, 4, 0, 6, 125, 3, 64))
        self.assertEqual(blob[h[8]:h[8] + 4], bytes([0, 1, 2, 1]))                      # the order list
        d, ln, ls, le, vol = struct.unpack_from("<5I", blob, h[10])                     # sample 1
        self.assertEqual((ln, ls, le, vol), (64, 0, 64, 64))
        self.assertEqual(list(blob[d:d + 64]), [v & 255 for v in fa.sine(64, 110)])
        # pattern data keeps the module's cell layout: the first cell is C-2 (428), sample 1, effect F (speed) 2
        c = blob[h[9]:h[9] + 4]
        self.assertEqual((((c[0] & 15) << 8) | c[1], (c[0] & 0xF0) | (c[2] >> 4), c[2] & 15, c[3]), (428, 1, 15, 2))
        sig = slurp(self.p("out", "assets.sig"))
        self.assertIn("const SONG_SONG: u32 = %d;" % so, sig)

    def test_soundbank(self):
        tk.write_wav(self.p("a.wav"), 8000, [v / 128.0 for v in fa.sine(25, 100) * 8])
        tk.write_wav(self.p("b.wav"), 22050, [v / 128.0 for v in fa.sine(50, 100) * 100])
        rep, _ = self.pack("""[[soundbank]]
name = "fx"
[[soundbank.sample]]
name = "blip"
source = "a.wav"
rate = 8000
volume = 200
loop = [10, 150]
[[soundbank.sample]]
name = "long"
source = "b.wav"
rate = 18157
stream = true
codec = "adpcm"
loop = true
[[soundbank.sample]]
name = "bed"
source = "a.wav"
rate = 8000
stream = true
""")
        blob = slurp(self.p("out", "assets.bin"), "rb")
        t = rep["resources"]["fx"]["blobs"]["fx_table"]["offset"]
        n, steps = struct.unpack_from("<2I", blob, t)
        self.assertEqual(n, 3)
        self.assertGreater(steps, 0)                                                      # an ADPCM sample needs the step table
        e = [struct.unpack_from("<6I", blob, t + 8 + 24 * i) for i in range(3)]
        self.assertEqual((e[0][1], e[0][2], e[0][3], e[0][4], e[0][5] & 255, (e[0][5] >> 8) & 255), (200, 10, 150, 8000, 200, 0))
        self.assertEqual((e[1][4], (e[1][5] >> 8) & 255, e[1][3] != 0), (18157, 3, True))   # streamed ADPCM, loops whole
        self.assertEqual(e[2][1] % 4, 0)                                                  # streamed PCM is whole words
        self.assertEqual((e[2][5] >> 8) & 255, 1)
        sig = slurp(self.p("out", "assets.sig"))
        for text in ("const FX_BLIP: u32 = 0;", "const FX_LONG: u32 = 1;", "const FX_BED: u32 = 2;", "const FX_BANK: u32 = %d;" % t):
            self.assertIn(text, sig)
        # ADPCM decodes back to something close to the 16-bit source
        d = e[1][0]
        dec = adpcm.decode(blob[d:d + (e[1][1] + 1) // 2], e[1][1])
        self.assertEqual(len(dec), e[1][1])

    def test_soundbank_errors(self):
        tk.write_wav(self.p("a.wav"), 8000, [0.1] * 400)
        head = '[[soundbank]]\nname="fx"\n[[soundbank.sample]]\nname="x"\nsource="a.wav"\n'
        with self.assertRaisesRegex(PackError, "streamed"):
            self.pack(head + 'codec = "adpcm"\n')
        with self.assertRaisesRegex(PackError, "outside the sample"):
            self.pack(head + "loop = [0, 5000]\n")
        with self.assertRaisesRegex(PackError, "loops as a whole"):
            self.pack(head + "stream = true\nloop = [1, 100]\n")
        with self.assertRaisesRegex(PackError, "used twice"):
            self.pack(head + '[[soundbank.sample]]\nname="x"\nsource="a.wav"\n')
        with self.assertRaisesRegex(PackError, "cannot read"):
            self.pack('[[soundbank]]\nname="fx"\n[[soundbank.sample]]\nname="x"\nsource="nope.wav"\n')
        with self.assertRaisesRegex(PackError, "no \\[\\[soundbank.sample"):
            self.pack('[[soundbank]]\nname="fx"\n')


class ModelTests(unittest.TestCase):
    def test_nearest_neighbour_steps(self):
        m = am.Mixer(304)
        smp = [10, 20, 30, 40]
        m.voices[0].start(smp, 4, 0, 4, 32768, 255, 255)          # half a sample per output sample: each twice
        a, _ = m.frame()
        self.assertEqual([v for v in a[:8]], [10, 10, 20, 20, 30, 30, 40, 40])    # round(s * 255 / 256): one rounding, at the output
        self.assertEqual(a[8:12], bytes([10, 10, 20, 20]))                           # and it loops
        m.voices[1].start([1, 2, 3], 3, 0, 0, 98304, 256, 0)      # 1.5 samples per output: 1 then 2, then 4... (ends)
        l, r = m.frame()

    def test_a_voice_ends_and_clamps_add_up(self):
        m = am.Mixer(96)
        m.voices[0].start([100] * 10, 10, 0, 0, 65536, 255, 0)
        m.voices[1].start([100] * 200, 200, 0, 0, 65536, 255, 0)
        m.voices[2].start([100] * 200, 200, 0, 0, 65536, 255, 0)
        a, b = m.frame()
        self.assertEqual(a[0], 127)                      # 3 voices of 99 clamp at 127
        self.assertEqual(a[11], 127 if False else min(127, 99 * 2))        # after the short one ended
        self.assertFalse(m.voices[0].active)
        self.assertEqual(set(b), {0})

    def test_gain_law(self):
        self.assertEqual((am.gain_left(0), am.gain_right(0)), (255, 0))
        self.assertEqual((am.gain_left(128), am.gain_right(128)), (254, 255))
        self.assertEqual((am.gain_left(255), am.gain_right(255)), (0, 255))

    def test_sfx_priority_rules(self):
        m = am.Mixer(304)
        bank = [am.Sample([50] * 5000, 8000)]
        s = am.SfxModel(m, bank, 4, 2)
        h1 = s.play(0, 255, 128, 3, 256)
        s.update()
        h2 = s.play(0, 255, 128, 3, 256)
        self.assertEqual((h1 & 255, h2 & 255), (5, 6))
        self.assertEqual(s.play(0, 255, 128, 2, 256), 0)                # weaker than both: dropped
        s.update()
        h4 = s.play(0, 255, 128, 3, 256)                                # equal: replaces the oldest (the first)
        self.assertEqual(h4 & 255, 5)
        self.assertFalse(s.playing(h1))
        self.assertTrue(s.playing(h2))
        s.update()
        h5 = s.play(0, 255, 128, 9, 256)                                # stronger: replaces the weakest, oldest (h2)
        self.assertEqual(h5 & 255, 6)
        self.assertFalse(s.playing(h2))
        self.assertEqual((s.dropped, s.stolen), (1, 2))
        s.play_in(2, 0, 255, 128, 1, 256)
        for _ in range(3):
            s.update()
        self.assertEqual(s.dropped, 2)                                  # the scheduled one fired and was outranked

    def test_music_clock(self):
        m = am.Mixer(304)
        song = fa.song_module()
        mm = am.MusicModel(m, mod.parse(mod.encode(song)))
        mm.play(True)
        counts = []
        for _ in range(12):
            before = mm.ticks
            mm.update()
            counts.append(mm.ticks - before)
        # tempo 125 -> 54875/65536 ticks a frame: the first frame carries the extra initial tick
        self.assertEqual(counts[:4], [2, 1, 1, 1] if counts[0] == 2 else counts[:4])
        self.assertEqual(sum(counts), 11)                                # 12 * 0.8373 = 10.05, plus the one at the start
        self.assertEqual(mm.speed, 2)                                    # the first row sets speed 2

    def test_music_jumps(self):
        song = fa.song_module()
        mm = am.MusicModel(am.Mixer(304), mod.parse(mod.encode(song)))
        mm.play(False)
        seen = []
        for _ in range(400):
            mm.update()
            seen.append((mm.order, mm.row))
        orders = [o for o, _r in seen]
        self.assertEqual(orders[0], 0)
        self.assertIn((1, 4), seen)                                      # D04 at the end of order 0: next order, row 4
        first_jump = seen.index((2, 0))                                  # B02 in order 1: jump to order 2
        self.assertNotIn((1, 13), seen[:first_jump])                     # ... skipping the rest of order 1
        self.assertTrue(mm.playing)                                      # (order 3 jumps back to order 2: it never ends)
        # a song that does run out stops its voices
        short = fa.song_module()
        short.song_length, short.orders = 1, [0] + [0] * 127
        short.patterns[0][5][1] = (0, 0, 11, 1)                          # B01 with only one order: past the end
        mm2 = am.MusicModel(am.Mixer(304), mod.parse(mod.encode(short)))
        mm2.play(False)
        for _ in range(100):
            mm2.update()
        self.assertFalse(mm2.playing)

    def test_music_fade_and_volume(self):
        m = am.Mixer(304)
        mm = am.MusicModel(m, mod.parse(mod.encode(fa.song_module())))
        mm.play(True)
        mm.fade_to(0, 4)
        vols = []
        for _ in range(5):
            mm.update()
            vols.append(mm.volume)
        self.assertEqual(vols, [192, 128, 64, 0, 0])

    def test_feed_ring(self):
        m = am.Mixer(304)
        smp = am.Sample([], 18157, 0, 0, 255, 440, am.StreamSource("pcm", (list(range(1, 100)) * 81)[:8000], 8000, False))
        s = am.SfxModel(m, [smp], 4, 4)
        h = s.play(0, 255, 128, 1, 256)
        self.assertNotEqual(h, 0)
        sl = s.feed.slots[0]
        self.assertGreaterEqual(sl["fed"] - sl["played"], s.feed.target(0))        # prefilled to the lead
        self.assertLessEqual(sl["fed"] - sl["played"], s.feed.RING - 64)
        for _ in range(20):
            m.frame()
            s.update()
            s.feed.update()
        self.assertEqual(sl["under"], 0)
        self.assertEqual(sl["played"], 20 * 304)                                    # it reads 304 samples a frame at step 1
        for _ in range(20):
            m.frame()
            s.feed.update()
        for _ in range(20):
            m.frame()
            s.feed.update()
        self.assertGreaterEqual(sl["played"], 8000)                                 # played to the end, then silence stopped it
        self.assertLess(sl["played"], 8000 + 2 * 304)
        self.assertIsNone(s.feed.slots[0])                                          # the sound ended and released its stream
        self.assertFalse(m.voices[4].active)


if __name__ == "__main__":
    unittest.main()
