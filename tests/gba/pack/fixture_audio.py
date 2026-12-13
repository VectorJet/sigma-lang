#!/usr/bin/env python3
"""Fixtures and checks for the audio engine (gba::mixer, music, sfx, audio).

    fixture_audio.py OUTDIR                       writes OUTDIR/<name>/ (one ROM project each)
    fixture_audio.py --check NAME DUMP OUTDIR     compares the memory dump with the reference model
    fixture_audio.py --capture NAME WAV OUTDIR    checks audio recorded from the emulator (see capture_audio.sh)

The dump checks are sample exact: the ROM logs every frame's output buffers (the bytes the DMA feeds to
the sound FIFOs) and the Python models in tools/gba/pack/audiomodel.py must reproduce them. The capture
checks listen to what the emulator actually plays.
"""
import json
import math
import os
import struct
import sys

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(here, "..", "..", "..", "tools", "gba"))
from pack import audiomodel as am, testkit as tk, verify   # noqa: E402

LOG = 33701888                      # 0x02024000: per-frame copies of the output buffers


def write(path, text):
    with open(path, "w") as f:
        f.write(text)


def hang():
    return "    limit[1 == 1] {\n        video::wait_vblank[];\n    };\n}\n"


def sine(n, amp=100, phase=0.0):
    return [int(round(amp * math.sin(2 * math.pi * (i / n + phase)))) for i in range(n)]


def saw(n, amp=90):
    return [int(round(-amp + 2 * amp * i / (n - 1))) for i in range(n)]


def noise(n, seed=3, amp=110):
    r = __import__("random").Random(seed)
    return [r.randrange(-amp, amp + 1) for _ in range(n)]


# ───────────────────────────── the mixer, sample exact ─────────────────────────────

MIX_SAMPLES = {"sine": sine(32), "saw": saw(500), "noise": noise(100), "tone": sine(64, 120)}
MIX_FRAMES = 40
# (frame, action ...): a script both the ROM and the model run
MIX_SCRIPT = [
    (0, "start", 0, "sine", 0, 32, 8000, 255, 0),
    (0, "start", 1, "saw", 0, 0, 7000, 0, 255),            # plays through once and ends mid-frame
    (5, "step", 0, 12000),
    (8, "start", 2, "noise", 20, 80, 17000, 100, 200),     # loops inside the sample, steps more than 1
    (12, "vol", 2, 255, 30),
    (15, "start_at", 3, "tone", 0, 64, 5000, 180, 180, 10),
    (20, "stop", 0),
    (25, "master", 128),
    (30, "start", 4, "saw", 100, 140, 44000, 255, 255),    # a step bigger than the loop
]


def mix_sigma(script):
    out = []
    for act in script:
        f, kind = act[0], act[1]
        if kind in ("start", "start_at"):
            v, name, ls, le, hz, vl, vr = act[2:9]
            off = "assets::SMP_OFFSET + %d" % MIX_OFFSETS[name]
            length = len(MIX_SAMPLES[name])
            body = "mixer::start_voice%s[%d, packed::blob[] + %s, %d, %d, %d, mixer::native_step[%d], %d, %d%s];" % (
                "_at" if kind == "start_at" else "", v, off, length, ls, le, hz, vl, vr, ", %d" % act[9] if kind == "start_at" else "")
        elif kind == "step":
            body = "mixer::set_step[%d, mixer::native_step[%d]];" % (act[2], act[3])
        elif kind == "vol":
            body = "mixer::set_volume[%d, %d, %d];" % act[2:5]
        elif kind == "stop":
            body = "mixer::stop_voice[%d];" % act[2]
        elif kind == "master":
            body = "mixer::set_master[%d];" % act[2]
        out.append("        if[f == %d] {\n            %s\n        };" % (f, body))
    return "\n".join(out)


def sample_blob():
    data, offs = bytearray(), {}
    for name, s in MIX_SAMPLES.items():
        offs[name] = len(data)
        data += bytes(v & 255 for v in s)
    return bytes(data), offs


_blob, MIX_OFFSETS = sample_blob()


def run_mix_model(script, frames, n=304):
    m = am.Mixer(n)
    out = []
    for f in range(frames):
        for act in script:
            if act[0] != f:
                continue
            kind = act[1]
            if kind in ("start", "start_at"):
                v, name, ls, le, hz, vl, vr = act[2:9]
                m.voices[v].start(MIX_SAMPLES[name], len(MIX_SAMPLES[name]), ls, le, m.native_step(hz), vl, vr,
                                  act[9] if kind == "start_at" else 0)
            elif kind == "step":
                m.voices[act[2]].step = m.native_step(act[3])
            elif kind == "vol":
                m.voices[act[2]].vl, m.voices[act[2]].vr = act[3], act[4]
            elif kind == "stop":
                m.voices[act[2]].active = False
            elif kind == "master":
                m.master = act[2]
        out.append(m.frame())
    return out


def mix(out):
    os.makedirs(os.path.join(out, "art"), exist_ok=True)
    with open(os.path.join(out, "art", "smp.bin"), "wb") as f:
        f.write(_blob)
    write(os.path.join(out, "assets.toml"), '[[data]]\nname = "smp"\nsource = "art/smp.bin"\ncompress = "none"\n')
    write(os.path.join(out, "main.sig"), """use[gba::regs];
use[gba::video];
use[gba::dma];
use[gba::mixer];
use[gba::packed];
use[assets];

const LOG: u32 = %d;

func all_done[] {
    regs::write32[33554432, 1];
}

func main[] {
    video::mode0[0];
    mixer::init[304];
    limit[fi = 0][fi < %d][fi += 1] {
        expr f: u32 = fi as u32;
        video::wait_vblank[];
        mixer::vblank[];
%s
        mixer::mix[];
        dma::copy32[LOG + f * 608, mixer::last_left[], 76];
        dma::copy32[LOG + f * 608 + 304, mixer::last_right[], 76];
    };
    regs::write32[33554436, mixer::underruns[]];
    all_done[];
""" % (LOG, MIX_FRAMES, mix_sigma(MIX_SCRIPT)) + hang())


def check_mix(dump, out):
    hw = verify.Hw(dump)
    # the log lives above the 256 KiB the dump holds? no: 0x02024000 is inside it
    want = run_mix_model(MIX_SCRIPT, MIX_FRAMES)
    bad = 0
    base = LOG - 0x02000000
    under = struct.unpack_from("<I", hw.ewram, 4)[0]
    if under != 0:
        print("FAIL the mixer underran %d times" % under)
        bad += 1
    for f in range(MIX_FRAMES):
        a = bytes(hw.ewram[base + f * 608:base + f * 608 + 304])
        b = bytes(hw.ewram[base + f * 608 + 304:base + f * 608 + 608])
        for side, got, exp in (("left", a, want[f][0]), ("right", b, want[f][1])):
            if got != exp:
                i = next(i for i in range(304) if got[i] != exp[i])
                print("FAIL frame %d %s: first difference at sample %d: %d, model %d" % (f, side, i, got[i], exp[i]))
                bad += 1
                break
    loud = sum(1 for f in range(MIX_FRAMES) if any(want[f][0]))
    print("  %d of %d frames carry sound on the left" % (loud, MIX_FRAMES))
    return bad


# ───────────────────── what the emulator actually plays: pitch and stereo ─────────────────────

TONE_L, TONE_R = 344.5, 689.0                # 32- and 16-sample sine cycles at 11025 Hz
TONE_STOP_L, TONE_STOP_R, TONE_END = 300, 480, 600       # frames (59.73 per second)


def tone(out):
    """A 344 Hz sine in the left channel only and a 689 Hz sine in the right only, then the left stops,
    then the right: the capture shows each channel's pitch, no leakage between them, and silence."""
    os.makedirs(os.path.join(out, "art"), exist_ok=True)
    data = bytes(v & 255 for v in sine(32, 100) + sine(16, 100))
    open(os.path.join(out, "art", "smp.bin"), "wb").write(data)
    write(os.path.join(out, "assets.toml"), '[[data]]\nname = "smp"\nsource = "art/smp.bin"\ncompress = "none"\n')
    write(os.path.join(out, "main.sig"), """use[gba::video];
use[gba::mixer];
use[gba::packed];
use[assets];

func main[] {
    video::mode0[0];
    mixer::init[304];
    mut f: u32 = 0;
    limit[1 == 1] {
        video::wait_vblank[];
        mixer::vblank[];
        if[f == 0] {
            mixer::start_voice[0, packed::blob[] + assets::SMP_OFFSET, 32, 0, 32, mixer::native_step[11025], 255, 0];
            mixer::start_voice[1, packed::blob[] + assets::SMP_OFFSET + 32, 16, 0, 16, mixer::native_step[11025], 0, 255];
        };
        if[f == %d] {
            mixer::stop_voice[0];
        };
        if[f == %d] {
            mixer::stop_voice[1];
        };
        mixer::mix[];
        set f = f + 1;
    };
}
""" % (TONE_STOP_L, TONE_STOP_R))


def capture_tone(wav, out):
    from pack import audiocheck as ac
    L, R = ac.load(wav)
    t0 = ac.onset(L) if ac.onset(L) is not None else ac.onset(R)
    bad = 0
    if t0 is None:
        print("FAIL no sound was recorded")
        return 1
    fps = 59.7275
    window = lambda ch, f0, f1: ac.segment(ch, t0 + f0 / fps + 0.3, t0 + f1 / fps - 0.1)

    def check(name, ok, detail=""):
        nonlocal bad
        print("  %s %s %s" % ("ok  " if ok else "FAIL", name, detail))
        if not ok:
            bad += 1
    fl, ml = ac.peak_freq(window(L, 0, TONE_STOP_L))
    fr, mr = ac.peak_freq(window(R, 0, TONE_STOP_L))
    check("left plays %.1f Hz" % TONE_L, abs(fl - TONE_L) < TONE_L * 0.02, "(measured %.1f)" % fl)
    check("right plays %.1f Hz" % TONE_R, abs(fr - TONE_R) < TONE_R * 0.02, "(measured %.1f)" % fr)
    leak_l = ac.band_energy(window(L, 0, TONE_STOP_L), TONE_R) / max(ml, 1)
    leak_r = ac.band_energy(window(R, 0, TONE_STOP_L), TONE_L) / max(mr, 1)
    check("no right tone in the left channel", leak_l < 0.05, "(%.3f)" % leak_l)
    check("no left tone in the right channel", leak_r < 0.05, "(%.3f)" % leak_r)
    after_l = ac.rms(window(L, TONE_STOP_L + 10, TONE_STOP_R))
    still_r = ac.rms(window(R, TONE_STOP_L + 10, TONE_STOP_R))
    check("left falls silent when its voice stops", after_l < 0.05 * ac.rms(window(L, 0, TONE_STOP_L)), "(rms %.1f)" % after_l)
    check("right plays on", still_r > 0.5 * ac.rms(window(R, 0, TONE_STOP_L)), "(rms %.1f)" % still_r)
    end_r = ac.rms(window(R, TONE_STOP_R + 10, TONE_END))
    check("right falls silent when its voice stops", end_r < 0.05 * ac.rms(window(R, 0, TONE_STOP_L)), "(rms %.1f)" % end_r)
    return bad


# ─────────────────────── sound effects: priorities, stealing, the schedule ───────────────────────

SFX_SAMPLES = [
    # name, samples, rate, loop, volume
    ("blip", sine(25, 110) * 96, 8000, False, 255),
    ("boom", noise(3000, 7, 120), 8000, False, 200),
    ("hum", sine(64, 100), 11025, True, 255),
    ("zap", saw(3000, 100), 11025, False, 128),
]
SFX_FRAMES = 44
# (frame, "play", sample, vol, pan, priority, pitch) | "play_in" frames sample vol pan prio pitch | "stop" n-th handle | "vol" v | "stop_all"
SFX_SCRIPT = [
    (0, "play", 2, 255, 128, 1, 256),
    (0, "play", 1, 255, 128, 1, 256),
    (0, "play", 3, 255, 128, 2, 256),
    (0, "play", 0, 255, 128, 1, 256),
    (3, "play", 0, 220, 100, 1, 256),         # every voice busy: replaces the oldest of the weakest
    (5, "play", 3, 255, 128, 0, 256),         # weaker than all of them: dropped
    (6, "play_in", 10, 1, 255, 64, 3, 256),
    (8, "stop", 2),
    (9, "vol", 128),
    (10, "play", 2, 255, 0, 1, 512),
    (12, "play_in", 0, 0, 255, 255, 2, 128),
    (20, "stop_all",),
    (22, "play", 0, 255, 128, 5, 256),
    (22, "play", 2, 200, 40, 1, 256),
    (30, "play", 1, 255, 20, 1, 256),
    (30, "play", 2, 255, 230, 1, 256),
    (30, "play", 3, 255, 128, 2, 300),
    (30, "play", 0, 255, 128, 3, 256),
    (30, "play", 3, 255, 128, 2, 256),        # five sounds, four voices: the weakest oldest goes
    (31, "play", 0, 255, 128, 1, 256),        # outranked by everything now sounding: dropped
]


def sfx_sigma(script):
    out, k = [], 0
    for act in script:
        f, kind = act[0], act[1]
        if kind == "play":
            si, vol, pan, prio, pitch = act[2:7]
            body = "put[%d, sfx::play[assets::FX_BANK, %d, %d, %d, %d, %d]];" % (k, si, vol, pan, prio, pitch)
            k += 1
        elif kind == "play_in":
            body = "expr q%d: bool = sfx::play_in[%d, assets::FX_BANK, %d, %d, %d, %d, %d];" % ((f * 100 + k,) + act[2:8])
        elif kind == "stop":
            body = "sfx::stop[regs::read32[RES + 8 + %d * 4]];" % (act[2])
        elif kind == "vol":
            body = "sfx::set_volume[%d];" % act[2]
        elif kind == "stop_all":
            body = "sfx::stop_all[];"
        out.append("        if[f == %d] {\n            %s\n        };" % (f, body))
    return "\n".join(out)


def sfx(out):
    os.makedirs(os.path.join(out, "art"), exist_ok=True)
    toml = "[[soundbank]]\nname = \"fx\"\n"
    for name, data, rate, loop, vol in SFX_SAMPLES:
        tk.write_wav(os.path.join(out, "art", name + ".wav"), rate, [v / 128.0 for v in data])
        toml += '\n[[soundbank.sample]]\nname = "%s"\nsource = "art/%s.wav"\nrate = %d\nvolume = %d\n' % (name, name, rate, vol)
        if loop:
            toml += "loop = true\n"
    write(os.path.join(out, "assets.toml"), toml)
    write(os.path.join(out, "main.sig"), """use[gba::regs];
use[gba::video];
use[gba::dma];
use[gba::mixer];
use[gba::sfx];
use[assets];

const LOG: u32 = %d;
const RES: u32 = 33554432;

func put[i: u32, v: u32] {
    regs::write32[RES + 8 + i * 4, v];
}

func all_done[] {
    regs::write32[RES + 12, 1];
}

func main[] {
    video::mode0[0];
    mixer::init[304];
    sfx::init[4, 4];
    limit[fi = 0][fi < %d][fi += 1] {
        expr f: u32 = fi as u32;
        video::wait_vblank[];
        mixer::vblank[];
%s
        sfx::update[];
        mixer::mix[];
        dma::copy32[LOG + f * 608, mixer::last_left[], 76];
        dma::copy32[LOG + f * 608 + 304, mixer::last_right[], 76];
    };
    regs::write32[RES + 4, mixer::underruns[]];
    regs::write32[RES + 400, sfx::dropped[]];
    regs::write32[RES + 404, sfx::stolen[]];
    regs::write32[RES, 1];
    all_done[];
""" % (LOG, SFX_FRAMES, sfx_sigma(SFX_SCRIPT)) + hang())


def sfx_bank_from_blob(out):
    rep = json.load(open(os.path.join(out, "assets.json")))
    blob = open(os.path.join(out, "assets.bin"), "rb").read()
    toff = rep["resources"]["fx"]["blobs"]["fx_table"]["offset"]
    n = struct.unpack_from("<I", blob, toff)[0]
    bank = []
    for i in range(n):
        d, ln, ls, le, rate, info = struct.unpack_from("<6I", blob, toff + 8 + i * 24)
        data = [b - 256 if b > 127 else b for b in blob[d:d + ln]]
        bank.append(am.Sample(data, rate, ls, le, info & 255, info >> 16))
    return bank


def run_sfx_model(bank, script, frames):
    m = am.Mixer(304)
    s = am.SfxModel(m, bank, 4, 4)
    handles, out = [], []
    for f in range(frames):
        for act in script:
            if act[0] != f:
                continue
            kind = act[1]
            if kind == "play":
                handles.append(s.play(*act[2:7]))
            elif kind == "play_in":
                s.play_in(*act[2:8])
            elif kind == "stop":
                s.stop(handles[act[2]])
            elif kind == "vol":
                s.volume = act[2]
            elif kind == "stop_all":
                s.stop_all()
        s.update()
        s.feed.update()
        out.append(m.frame())
    return handles, out, s


def check_sfx(dump, out):
    hw = verify.Hw(dump)
    bank = sfx_bank_from_blob(out)
    handles, want, model = run_sfx_model(bank, SFX_SCRIPT, SFX_FRAMES)
    bad = 0
    res = struct.unpack_from("<2I", hw.ewram, 0)
    if res != (1, 0):
        print("FAIL finished/underruns: %r" % (res,))
        bad += 1
    got = struct.unpack_from("<%dI" % len(handles), hw.ewram, 8)
    if list(got) != handles:
        print("FAIL handles %r, model %r" % (list(got), handles))
        bad += 1
    drops, steals = struct.unpack_from("<2I", hw.ewram, 400)
    if (drops, steals) != (model.dropped, model.stolen):
        print("FAIL dropped/stolen %r, model %r" % ((drops, steals), (model.dropped, model.stolen)))
        bad += 1
    base = LOG - 0x02000000
    for f in range(SFX_FRAMES):
        a = bytes(hw.ewram[base + f * 608:base + f * 608 + 304])
        b = bytes(hw.ewram[base + f * 608 + 304:base + f * 608 + 608])
        for side, g, e in (("left", a, want[f][0]), ("right", b, want[f][1])):
            if g != e:
                i = next(i for i in range(304) if g[i] != e[i])
                print("FAIL frame %d %s: first difference at sample %d: %d, model %d" % (f, side, i, g[i], e[i]))
                bad += 1
                break
    print("  handles %s; %d dropped, %d replaced" % (handles, model.dropped, model.stolen))
    return bad


# ─────────────────────────── the tracker, sample exact ───────────────────────────

MUSIC_FRAMES = 150
MUSIC_SCRIPT = [(30, "sep", 256), (50, "fade", 64, 20), (80, "pause", True), (90, "pause", False), (110, "volume", 256)]
PERIODS = [428, 381, 339, 320, 285, 254, 226, 214]


def song_module():
    from pack import mod
    m = mod.Module()
    m.title = "audio test"
    m.channels = 4
    sq = [100] * 8 + [-100] * 8
    m.samples = [
        mod.Sample("sine", sine(64, 110), 64, 0, 0, 64),
        mod.Sample("saw", saw(128, 100), 48, 0, 32, 128),
        mod.Sample("noise", noise(800, 5, 120), 40, 0, 0, 0),
        mod.Sample("sine2", sine(32, 90), 64, 0, 0, 32),
        mod.Sample("square", sq, 32, 0, 0, 16),
    ]
    empty = (0, 0, 0, 0)

    def pattern(fill):
        rows = [[empty] * 4 for _ in range(64)]
        fill(rows)
        return rows

    def p0(r):
        r[0][0] = (428, 1, 15, 2)             # speed 2
        r[0][1] = (214, 2, 0, 0)
        r[0][3] = (339, 4, 10, 0x04)          # volume slide up
        r[1][3] = (0, 0, 10, 0x02)
        for i in range(0, 31, 4):
            r[i][2] = (0, 3, 0, 0) if i == 0 else (PERIODS[i // 4 % 8], 3, 12, 20 + i) if False else (428 + (i % 8) * 20, 3, 12, 40 + i)
        for i, row in enumerate(range(2, 30, 3)):
            r[row][0] = (PERIODS[i % 8], 1 if i % 3 else 5, 12 if i % 2 else 0, 48 + i)
        r[6][1] = (320, 2, 1, 4)              # portamento up while it plays
        r[12][1] = (0, 0, 2, 3)               # portamento down
        r[16][0] = (254, 1, 15, 200)          # tempo 200
        r[20][2] = (360, 3, 9, 1)             # sample offset
        r[24][3] = (254, 4, 12, 0)            # volume 0, then slide up
        r[25][3] = (0, 0, 10, 0x30)
        r[30][1] = (226, 2, 13, 4)            # pattern break: next order, row 4

    def p1(r):
        for i, row in enumerate(range(4, 20, 2)):
            r[row][0] = (PERIODS[(i * 3) % 8], 5, 0, 0)
            r[row][2] = (PERIODS[(i * 5) % 8] * 2 // 2, 1, 12, 64 - 4 * i)
        r[8][3] = (381, 4, 15, 3)             # speed 3
        r[12][3] = (285, 4, 11, 2)            # position jump to order 2

    def p2(r):
        r[0][0] = (214, 1, 12, 64)
        r[0][1] = (428, 4, 0, 0)
        r[2][2] = (200, 3, 0, 0)
        for row in range(4, 40, 4):
            r[row][1] = (PERIODS[row // 4 % 8], 2, 10, 0x01 if row % 8 else 0x20)
        r[10][0] = (254, 5, 12, 16)
        r[20][3] = (339, 1, 15, 100)          # tempo 100

    m.patterns = [pattern(p0), pattern(p1), pattern(p2)]
    m.orders = [0, 1, 2, 1] + [0] * 124
    m.song_length = 4
    m.restart = 0
    return m


def run_music_model(frames, script, n=304):
    mixer = am.Mixer(n)
    from pack import mod
    module = mod.parse(mod.encode(song_module()))
    mm = am.MusicModel(mixer, module)
    mm.play(True)
    out = []
    for f in range(frames):
        for act in script:
            if act[0] != f:
                continue
            kind = act[1]
            if kind == "sep":
                mm.set_separation(act[2])
            elif kind == "fade":
                mm.fade_to(act[2], act[3])
            elif kind == "pause":
                mm.pause(act[2])
            elif kind == "volume":
                mm.set_volume(act[2])
        mm.update()
        out.append(mixer.frame())
    return out, mm


def music_sigma(script):
    out = []
    for act in script:
        f, kind = act[0], act[1]
        body = {"sep": "music::set_separation[%d];", "fade": "music::fade_to[%d, %d];",
                "pause": "music::pause[%s];", "volume": "music::set_volume[%d];"}[kind]
        args = tuple(("true" if v else "false") if isinstance(v, bool) else v for v in act[2:])
        out.append("        if[f == %d] {\n            %s\n        };" % (f, body % args))
    return "\n".join(out)


def music(out):
    from pack import mod
    os.makedirs(os.path.join(out, "art"), exist_ok=True)
    open(os.path.join(out, "art", "song.mod"), "wb").write(mod.encode(song_module()))
    write(os.path.join(out, "assets.toml"), '[[music]]\nname = "song"\nsource = "art/song.mod"\n')
    write(os.path.join(out, "main.sig"), """use[gba::regs];
use[gba::video];
use[gba::dma];
use[gba::mixer];
use[gba::music];
use[assets];

const LOG: u32 = %d;

func all_done[] {
    regs::write32[33554436, 1];
}

func main[] {
    video::mode0[0];
    mixer::init[304];
    music::init[];
    music::play[assets::SONG_SONG, true];
    limit[fi = 0][fi < %d][fi += 1] {
        expr f: u32 = fi as u32;
        video::wait_vblank[];
        mixer::vblank[];
%s
        music::update[];
        mixer::mix[];
        dma::copy32[LOG + f * 608, mixer::last_left[], 76];
        dma::copy32[LOG + f * 608 + 304, mixer::last_right[], 76];
    };
    regs::write32[33554440, mixer::underruns[]];
    regs::write32[33554444, music::ticks[]];
    regs::write32[33554448, music::order[]];
    regs::write32[33554452, music::row[]];
    regs::write32[33554432, 1];
    all_done[];
""" % (LOG, MUSIC_FRAMES, music_sigma(MUSIC_SCRIPT)) + hang())


def check_music(dump, out):
    hw = verify.Hw(dump)
    want, mm = run_music_model(MUSIC_FRAMES, MUSIC_SCRIPT)
    bad = 0
    fin, _a, under, ticks, order, row = struct.unpack_from("<6I", hw.ewram, 0)
    if (fin, under) != (1, 0):
        print("FAIL finished/underruns: %r" % ((fin, under),))
        bad += 1
    if (ticks, order, row) != (mm.ticks, mm.order, mm.row):
        print("FAIL sequencer ended at tick %d order %d row %d, model tick %d order %d row %d" % (ticks, order, row, mm.ticks, mm.order, mm.row))
        bad += 1
    base = LOG - 0x02000000
    for f in range(MUSIC_FRAMES):
        a = bytes(hw.ewram[base + f * 608:base + f * 608 + 304])
        b = bytes(hw.ewram[base + f * 608 + 304:base + f * 608 + 608])
        for side, g, e in (("left", a, want[f][0]), ("right", b, want[f][1])):
            if g != e:
                i = next(i for i in range(304) if g[i] != e[i])
                print("FAIL frame %d %s: first difference at sample %d: %d, model %d" % (f, side, i, g[i], e[i]))
                bad += 1
                break
        if bad > 4:
            break
    print("  %d ticks, ended at order %d row %d; %d of %d frames audible" % (
        mm.ticks, mm.order, mm.row, sum(1 for f in range(MUSIC_FRAMES) if any(want[f][0]) or any(want[f][1])), MUSIC_FRAMES))
    return bad


# ───────────────────── the tracker as the emulator plays it: pitch, stereo, timing ─────────────────────

def musictone_module():
    from pack import mod
    m = mod.Module()
    m.title = "pitch"
    m.channels = 4
    m.samples = [mod.Sample("sine", sine(32, 100), 64, 0, 0, 32)]
    empty = (0, 0, 0, 0)
    rows = [[empty] * 4 for _ in range(64)]
    rows[0][0] = (428, 1, 0, 0)               # left: C-2 -> 3546895 / 428 / 32 = 259 Hz
    rows[0][1] = (214, 1, 0, 0)               # right: C-3 -> 518 Hz
    rows[16][0] = (285, 1, 0, 0)              # left: G-2 after 16 rows (1.92 s) -> 389 Hz
    rows[40][0] = (0, 0, 12, 0)               # left: volume 0 after 40 rows (4.8 s)
    m.patterns = [rows]
    m.orders = [0] + [0] * 127
    m.song_length = 1
    m.restart = 0
    return m


def musictone(out):
    from pack import mod
    os.makedirs(os.path.join(out, "art"), exist_ok=True)
    open(os.path.join(out, "art", "song.mod"), "wb").write(mod.encode(musictone_module()))
    write(os.path.join(out, "assets.toml"), '[[music]]\nname = "song"\nsource = "art/song.mod"\n')
    write(os.path.join(out, "main.sig"), """use[gba::video];
use[gba::mixer];
use[gba::music];
use[assets];

func main[] {
    video::mode0[0];
    mixer::init[304];
    music::init[];
    music::set_separation[256];
    music::play[assets::SONG_SONG, true];
    limit[1 == 1] {
        video::wait_vblank[];
        mixer::vblank[];
        music::update[];
        mixer::mix[];
    };
}
""")


def capture_musictone(wav, out):
    from pack import audiocheck as ac
    L, R = ac.load(wav)
    t0 = ac.onset(L)
    bad = 0
    if t0 is None:
        print("FAIL no sound was recorded")
        return 1
    tick = lambda t: t0 + t / 50.0          # the song's clock: 50 ticks a second at tempo 125
    win = lambda ch, a, b: ac.segment(ch, tick(a) + 0.15, tick(b) - 0.05)

    def check(name, ok, detail=""):
        nonlocal bad
        print("  %s %s %s" % ("ok  " if ok else "FAIL", name, detail))
        if not ok:
            bad += 1
    f1, _ = ac.peak_freq(win(L, 10, 90))
    f2, _ = ac.peak_freq(win(R, 10, 90))
    check("channel 0 (left) plays C-2, 259 Hz", abs(f1 - 259.0) < 259.0 * 0.025, "(measured %.1f)" % f1)
    check("channel 1 (right) plays C-3, 518 Hz", abs(f2 - 518.0) < 518.0 * 0.025, "(measured %.1f)" % f2)
    leak = ac.band_energy(win(L, 10, 90), 518.0) / max(ac.band_energy(win(L, 10, 90), 259.0), 1)
    check("hard separation: the right channel's note is not in the left", leak < 0.05, "(%.3f)" % leak)
    f3, _ = ac.peak_freq(win(L, 110, 235))
    check("after row 16 the left channel plays G-2, 389 Hz", abs(f3 - 389.0) < 389.0 * 0.025, "(measured %.1f)" % f3)
    f4, _ = ac.peak_freq(win(R, 110, 235))
    check("the right channel plays on at 518 Hz", abs(f4 - 518.0) < 518.0 * 0.025, "(measured %.1f)" % f4)
    quiet = ac.rms(win(L, 250, 380))
    loud = ac.rms(win(L, 10, 90))
    check("row 40 sets the left channel's volume to 0", quiet < 0.05 * loud, "(rms %.1f vs %.1f)" % (quiet, loud))
    check("the right channel still sounds", ac.rms(win(R, 250, 380)) > 0.5 * ac.rms(win(R, 10, 90)))
    return bad


# ───────────────────── streamed sounds through the mixer: ring buffers ─────────────────────

STREAM_FRAMES = 100
STREAM_SCRIPT = [
    (0, "play", 0, 255, 0, 2, 256),             # a 3 s ADPCM sweep, left
    (0, "play", 1, 255, 255, 1, 256),           # a looping PCM bed, right
    (40, "play", 2, 255, 128, 1, 256),          # an ordinary effect on top
    (50, "play", 0, 200, 128, 2, 256),          # both streams are busy: dropped
    (70, "stop", 1),                            # the bed stops, its stream is free
    (72, "play", 1, 255, 128, 1, 300),          # and starts again, pitched up
    (90, "stop", 0),
]


def stream_bank(out):
    os.makedirs(os.path.join(out, "art"), exist_ok=True)
    tk.write_wav(os.path.join(out, "art", "long.wav"), 22050, tk.sweep(22050, 3.0, 200, 1500))
    tk.write_wav(os.path.join(out, "art", "bed.wav"), 11025, [v / 128.0 for v in sine(100, 100) * 10])
    tk.write_wav(os.path.join(out, "art", "blip.wav"), 8000, [v / 128.0 for v in sine(25, 110) * 96])
    write(os.path.join(out, "assets.toml"), """[[soundbank]]
name = "fx"

[[soundbank.sample]]
name = "long"
source = "art/long.wav"
rate = 18157
stream = true
codec = "adpcm"

[[soundbank.sample]]
name = "bed"
source = "art/bed.wav"
rate = 11025
stream = true
loop = true

[[soundbank.sample]]
name = "blip"
source = "art/blip.wav"
rate = 8000
""")


def streams(out):
    stream_bank(out)
    write(os.path.join(out, "main.sig"), """use[gba::regs];
use[gba::video];
use[gba::dma];
use[gba::mixer];
use[gba::sfx];
use[gba::feed];
use[assets];

const LOG: u32 = %d;
const RES: u32 = 33554432;

func put[i: u32, v: u32] {
    regs::write32[RES + 8 + i * 4, v];
}

func all_done[] {
    regs::write32[RES + 12, 1];
}

func main[] {
    video::mode0[0];
    mixer::init[304];
    feed::init[];
    sfx::init[4, 4];
    limit[fi = 0][fi < %d][fi += 1] {
        expr f: u32 = fi as u32;
        video::wait_vblank[];
        mixer::vblank[];
%s
        sfx::update[];
        feed::update[];
        mixer::mix[];
        dma::copy32[LOG + f * 608, mixer::last_left[], 76];
        dma::copy32[LOG + f * 608 + 304, mixer::last_right[], 76];
    };
    regs::write32[RES + 4, mixer::underruns[]];
    regs::write32[RES + 400, feed::underruns[0]];
    regs::write32[RES + 404, feed::underruns[1]];
    regs::write32[RES + 408, feed::fed[0]];
    regs::write32[RES + 412, feed::played[0]];
    regs::write32[RES + 416, feed::fed[1]];
    regs::write32[RES + 420, feed::played[1]];
    regs::write32[RES + 424, sfx::dropped[]];
    regs::write32[RES + 428, feed::active[0] as u32];
    regs::write32[RES + 432, feed::active[1] as u32];
    regs::write32[RES, 1];
    all_done[];
""" % (LOG, STREAM_FRAMES, sfx_sigma(STREAM_SCRIPT)) + hang())


def stream_bank_from_blob(out):
    from pack import adpcm
    rep = json.load(open(os.path.join(out, "assets.json")))
    blob = open(os.path.join(out, "assets.bin"), "rb").read()
    toff = rep["resources"]["fx"]["blobs"]["fx_table"]["offset"]
    n, steps = struct.unpack_from("<2I", blob, toff)
    bank = []
    for i in range(n):
        d, ln, ls, le, rate, info = struct.unpack_from("<6I", blob, toff + 8 + i * 24)
        flags = (info >> 8) & 255
        if flags & 1:
            codec = "adpcm" if flags & 2 else "pcm"
            nbytes = (ln + 1) // 2 if codec == "adpcm" else ln
            src = am.StreamSource(codec, list(blob[d:d + nbytes]), ln, le != 0)
            bank.append(am.Sample([], rate, 0, 0, info & 255, info >> 16, src))
        else:
            data = [b - 256 if b > 127 else b for b in blob[d:d + ln]]
            bank.append(am.Sample(data, rate, ls, le, info & 255, info >> 16))
    return bank


def check_streams(dump, out):
    hw = verify.Hw(dump)
    bank = stream_bank_from_blob(out)
    handles, want, model = run_sfx_model(bank, STREAM_SCRIPT, STREAM_FRAMES)
    bad = 0
    res = struct.unpack_from("<2I", hw.ewram, 0)
    if res != (1, 0):
        print("FAIL finished/mixer underruns: %r" % (res,))
        bad += 1
    got = struct.unpack_from("<%dI" % len(handles), hw.ewram, 8)
    if list(got) != handles:
        print("FAIL handles %r, model %r" % (list(got), handles))
        bad += 1
    u0, u1, fed0, pl0, fed1, pl1, dropped, act0, act1 = struct.unpack_from("<9I", hw.ewram, 400)
    f0, f1 = model.feed.slots
    if (u0, u1) != (0, 0):
        print("FAIL the feeder underran: %r" % ((u0, u1),))
        bad += 1
    if (act0, act1) != (int(f0 is not None), int(f1 is not None)):
        print("FAIL active streams %r, model %r" % ((act0, act1), (f0 is not None, f1 is not None)))
        bad += 1
    for k, (sl, fed, pl) in enumerate(((f0, fed0, pl0), (f1, fed1, pl1))):
        if sl is not None and (fed, pl) != (sl["fed"], sl["played"]):
            print("FAIL stream %d positions %r, model %r" % (k, (fed, pl), (sl["fed"], sl["played"])))
            bad += 1
    if dropped != model.dropped:
        print("FAIL dropped %d, model %d" % (dropped, model.dropped))
        bad += 1
    base = LOG - 0x02000000
    for f in range(STREAM_FRAMES):
        a = bytes(hw.ewram[base + f * 608:base + f * 608 + 304])
        b = bytes(hw.ewram[base + f * 608 + 304:base + f * 608 + 608])
        for side, g, e in (("left", a, want[f][0]), ("right", b, want[f][1])):
            if g != e:
                i = next(i for i in range(304) if g[i] != e[i])
                print("FAIL frame %d %s: first difference at sample %d: %d, model %d" % (f, side, i, g[i], e[i]))
                bad += 1
                break
        if bad > 4:
            break
    print("  handles %s; %d dropped" % (handles, model.dropped))
    return bad


# ───────────────── a late mix: the hardware replays, the counter notices, audio resumes ─────────────────

LATE_FRAMES = 24
LATE_SKIP = (7, 13)                       # frames whose mix[] is never called


def late(out):
    os.makedirs(os.path.join(out, "art"), exist_ok=True)
    open(os.path.join(out, "art", "smp.bin"), "wb").write(bytes(v & 255 for v in sine(32, 100)))
    write(os.path.join(out, "assets.toml"), '[[data]]\nname = "smp"\nsource = "art/smp.bin"\ncompress = "none"\n')
    write(os.path.join(out, "main.sig"), """use[gba::regs];
use[gba::video];
use[gba::dma];
use[gba::mixer];
use[gba::packed];
use[assets];

const LOG: u32 = %d;

func all_done[] {
    regs::write32[33554436, 1];
}

func main[] {
    video::mode0[0];
    mixer::init[304];
    mut k: u32 = 0;
    limit[fi = 0][fi < %d][fi += 1] {
        expr f: u32 = fi as u32;
        video::wait_vblank[];
        mixer::vblank[];
        if[f == 0] {
            mixer::start_voice[0, packed::blob[] + assets::SMP_OFFSET, 32, 0, 32, mixer::native_step[9000], 255, 120];
        };
        if[(f != %d) && (f != %d)] {
            mixer::mix[];
            dma::copy32[LOG + k * 608, mixer::last_left[], 76];
            dma::copy32[LOG + k * 608 + 304, mixer::last_right[], 76];
            set k = k + 1;
        };
    };
    regs::write32[33554440, mixer::underruns[]];
    regs::write32[33554444, mixer::frames_mixed[]];
    regs::write32[33554432, 1];
    all_done[];
""" % ((LOG, LATE_FRAMES) + LATE_SKIP) + hang())


def check_late(dump, out):
    hw = verify.Hw(dump)
    m = am.Mixer(304)
    m.voices[0].start(sine(32, 100), 32, 0, 32, m.native_step(9000), 255, 120)
    want = [m.frame() for f in range(LATE_FRAMES - len(LATE_SKIP))]
    bad = 0
    fin, _a, under, mixed = struct.unpack_from("<4I", hw.ewram, 0)
    if (fin, under, mixed) != (1, len(LATE_SKIP), LATE_FRAMES - len(LATE_SKIP)):
        print("FAIL finished/underruns/mixed %r, expected %r" % ((fin, under, mixed), (1, len(LATE_SKIP), LATE_FRAMES - len(LATE_SKIP))))
        bad += 1
    base = LOG - 0x02000000
    for k in range(len(want)):
        a = bytes(hw.ewram[base + k * 608:base + k * 608 + 304])
        b = bytes(hw.ewram[base + k * 608 + 304:base + k * 608 + 608])
        if a != want[k][0] or b != want[k][1]:
            print("FAIL mixed frame %d differs from the model after a skipped mix" % k)
            bad += 1
            break
    return bad


# ───────────────── the whole engine, listened to: music, an effect, volumes, fades ─────────────────

ENGINE_FRAMES = 460
ENGINE = dict(sfx_on=60, sfx_off=180, master=240, fade=300, fade_len=60)


def engine_module():
    from pack import mod
    m = mod.Module()
    m.title = "engine"
    m.channels = 4
    m.samples = [mod.Sample("sine", sine(32, 100), 64, 0, 0, 32)]
    empty = (0, 0, 0, 0)
    rows = [[empty] * 4 for _ in range(64)]
    rows[0][0] = (428, 1, 0, 0)               # channel 0 (left), 259 Hz, held
    m.patterns = [rows]
    m.orders = [0] + [0] * 127
    m.song_length = 1
    m.restart = 0
    return m


def engine(out):
    from pack import mod
    os.makedirs(os.path.join(out, "art"), exist_ok=True)
    open(os.path.join(out, "art", "song.mod"), "wb").write(mod.encode(engine_module()))
    tk.write_wav(os.path.join(out, "art", "beep.wav"), 11025, [v / 128.0 for v in sine(16, 100) * 40])
    write(os.path.join(out, "assets.toml"), """[[music]]
name = "song"
source = "art/song.mod"

[[soundbank]]
name = "fx"

[[soundbank.sample]]
name = "beep"
source = "art/beep.wav"
rate = 11025
loop = true
""")
    e = ENGINE
    write(os.path.join(out, "main.sig"), """use[gba::video];
use[gba::audio];
use[gba::music];
use[assets];

func main[] {
    video::mode0[0];
    audio::init[304, 4];
    music::set_separation[256];
    audio::play_music[assets::SONG_SONG, true];
    mut f: u32 = 0;
    mut beep: u32 = 0;
    limit[1 == 1] {
        video::wait_vblank[];
        audio::begin[];
        if[f == %d] {
            set beep = audio::play_sfx[assets::FX_BANK, assets::FX_BEEP, 255, 255, 1, 256];
        };
        if[f == %d] {
            audio::stop_sfx[beep];
        };
        if[f == %d] {
            audio::set_master_volume[128];
        };
        if[f == %d] {
            audio::fade_music[0, %d];
        };
        audio::end[];
        set f = f + 1;
    };
}
""" % (e["sfx_on"], e["sfx_off"], e["master"], e["fade"], e["fade_len"]))


def capture_engine(wav, out):
    from pack import audiocheck as ac
    L, R = ac.load(wav)
    t0 = ac.onset(L)
    bad = 0
    if t0 is None:
        print("FAIL no sound was recorded")
        return 1
    fps = 59.7275
    e = ENGINE
    win = lambda ch, a, b: ac.segment(ch, t0 + a / fps + 0.15, t0 + b / fps - 0.05)

    def check(name, ok, detail=""):
        nonlocal bad
        print("  %s %s %s" % ("ok  " if ok else "FAIL", name, detail))
        if not ok:
            bad += 1
    f_l, _ = ac.peak_freq(win(L, 5, e["sfx_on"]))
    check("the music plays on the left at 259 Hz", abs(f_l - 259.0) < 259.0 * 0.025, "(measured %.1f)" % f_l)
    check("the right channel is silent before the effect", ac.rms(win(R, 5, e["sfx_on"])) < 0.03 * ac.rms(win(L, 5, e["sfx_on"])))
    f_r, _ = ac.peak_freq(win(R, e["sfx_on"] + 5, e["sfx_off"]))
    check("the effect plays on the right at 689 Hz", abs(f_r - 689.0) < 689.0 * 0.025, "(measured %.1f)" % f_r)
    f_l2, _ = ac.peak_freq(win(L, e["sfx_on"] + 5, e["sfx_off"]))
    check("the music goes on underneath", abs(f_l2 - 259.0) < 259.0 * 0.025, "(measured %.1f)" % f_l2)
    check("stopping the effect silences the right channel", ac.rms(win(R, e["sfx_off"] + 8, e["master"])) < 0.03 * ac.rms(win(L, 5, e["sfx_on"])))
    before = ac.rms(win(L, e["sfx_off"] + 8, e["master"]))
    after = ac.rms(win(L, e["master"] + 8, e["fade"]))
    check("master volume 128 halves the level", 0.42 < after / before < 0.58, "(ratio %.2f)" % (after / before))
    end = ac.rms(win(L, e["fade"] + e["fade_len"] + 12, ENGINE_FRAMES))
    check("the fade takes the music to silence", end < 0.04 * before, "(rms %.1f)" % end)
    mid = ac.rms(win(L, e["fade"] + 18, e["fade"] + 46))
    check("... gradually", 0.1 * after < mid < 0.9 * after, "(rms mid-fade %.1f of %.1f)" % (mid, after))
    return bad


FIXTURES = {"mix": mix, "sfx": sfx, "music": music, "musictone": musictone, "streams": streams, "late": late, "engine": engine, "tone": tone}
CHECKS = {"mix": check_mix, "sfx": check_sfx, "music": check_music, "streams": check_streams, "late": check_late}
CAPTURES = {"tone": capture_tone, "musictone": capture_musictone, "engine": capture_engine}

if __name__ == "__main__":
    if sys.argv[1] == "--check":
        bad = CHECKS[sys.argv[2]](sys.argv[3], sys.argv[4])
        print("%s: %s" % (sys.argv[2], "FAILED (%d)" % bad if bad else "ok"))
        sys.exit(1 if bad else 0)
    if sys.argv[1] == "--capture":
        bad = CAPTURES[sys.argv[2]](sys.argv[3], sys.argv[4])
        print("%s capture: %s" % (sys.argv[2], "FAILED (%d)" % bad if bad else "ok"))
        sys.exit(1 if bad else 0)
    for name, fn in FIXTURES.items():
        os.makedirs(os.path.join(sys.argv[1], name), exist_ok=True)
        fn(os.path.join(sys.argv[1], name))
