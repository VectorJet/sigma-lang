"""Reference models of the audio engine: what the ARM mixer, the sequencer and the effects scheduler
must produce, written independently in Python. The emulator tests compare the engine's output buffers
with these, sample for sample."""

RATES = {96: 5734, 176: 10512, 224: 13379, 304: 18157, 352: 21024, 448: 26758, 528: 31536, 608: 36314,
         672: 40137, 704: 42048}
FRAME_CYCLES = 280896


def rate_of(n):
    return 16777216 // (FRAME_CYCLES // n)


def s16(x):
    return ((x + 32768) & 65535) - 32768


def clamp8(x):
    return max(-128, min(127, x))


class Voice:
    def __init__(self):
        self.active = False
        self.data = []
        self.end = 0
        self.lstart = 0
        self.loop = False
        self.idx = 0
        self.frac = 0              # fraction in the upper 16 bits of 32
        self.step = 0
        self.vl = 0
        self.vr = 0

    def start(self, data, length, loop_start, loop_end, step, vl, vr, offset=0):
        self.data = data
        self.step, self.vl, self.vr = step, vl, vr
        self.idx, self.frac = 0, 0
        if loop_end > loop_start and loop_end <= length:
            self.end, self.lstart, self.loop, self.active = loop_end, loop_start, True, True
        else:
            self.end, self.lstart, self.loop, self.active = length, 0, False, True
        if offset:
            if offset < self.end:
                self.idx = offset
            else:
                self.active = False

    def mix(self, accl, accr, n):
        """The inner loop of runtime/gba/mixer.s, step for step."""
        if not self.active:
            return
        i = 0
        idx, frac = self.idx, self.frac
        while i < n:
            if idx >= self.end:
                if not self.loop:
                    self.active = False
                    break
                idx = idx - self.end + self.lstart
                continue
            s = self.data[idx]
            accl[i] = s16(accl[i] + ((s * self.vl) >> 3))
            accr[i] = s16(accr[i] + ((s * self.vr) >> 3))
            frac += (self.step << 16) & 0xFFFFFFFF
            carry = 1 if frac > 0xFFFFFFFF else 0
            frac &= 0xFFFFFFFF
            idx += (self.step >> 16) + carry
            i += 1
        self.idx, self.frac = idx, frac


def mix_out(acc, gain):
    return bytes((clamp8((a * gain + 4096) >> 13)) & 255 for a in acc)


class Mixer:
    def __init__(self, n=304):
        self.n = n
        self.rate = rate_of(n)
        self.voices = [Voice() for _ in range(8)]
        self.master = 256

    def native_step(self, sample_hz):
        return (sample_hz * 65536) // self.rate

    def frame(self):
        accl, accr = [0] * self.n, [0] * self.n
        for v in self.voices:
            v.mix(accl, accr, self.n)
        return mix_out(accl, self.master), mix_out(accr, self.master)


class Sample:
    def __init__(self, data, rate, loop_start=0, loop_end=0, volume=255, base_hz=440, stream=None):
        self.data, self.rate = data, rate
        self.stream = stream
        self.loop_start, self.loop_end = loop_start, loop_end
        self.volume, self.base_hz = volume, base_hz


def gain_left(pan):
    return min(255, 2 * (255 - pan))


def gain_right(pan):
    return min(255, 2 * pan)


class SfxModel:
    """gba::sfx: voice allocation by priority, the schedule, handles."""

    def __init__(self, mixer, bank, first=4, count=4):
        self.m, self.bank, self.first, self.count = mixer, bank, first, count
        self.feed = FeedModel(mixer, self)
        self.gen = 1
        self.frame_no = 0
        self.volume = 256
        self.dropped = self.stolen = 0
        self.queue = [None] * 16
        self.user = [{"handle": 0, "priority": 0, "start": 0} for _ in range(8)]

    def effective(self, vol, default):
        return (((vol * default) // 255) * self.volume) >> 8

    def pick_voice(self, priority):
        for i in range(self.count):
            if not self.m.voices[self.first + i].active:
                return self.first + i
        best, bp, bs = -1, 0, 0
        for i in range(self.count):
            v = self.first + i
            p, st = self.user[v]["priority"], self.user[v]["start"]
            if best < 0 or p < bp or (p == bp and st < bs):
                best, bp, bs = v, p, st
        if best >= 0 and priority >= bp:
            self.stolen += 1
            return best
        return -1

    def play(self, idx, vol, pan, priority, pitch):
        smp = self.bank[idx]
        slot = -1
        if smp.stream is not None:
            slot = self.feed.alloc()
            if slot < 0:
                self.dropped += 1
                return 0
        v = self.pick_voice(priority)
        if v < 0:
            self.dropped += 1
            return 0
        eff = self.effective(vol, smp.volume)
        stp = (self.m.native_step(smp.rate) * pitch) // 256
        handle = (self.gen << 8) | (v + 1)
        self.gen += 1
        self.user[v] = {"handle": handle, "priority": priority, "start": self.frame_no}
        if smp.stream is not None:
            self.feed.begin(slot, v, handle, smp.stream, stp, eff * gain_left(pan) // 255, eff * gain_right(pan) // 255)
        else:
            self.m.voices[v].start(smp.data, len(smp.data), smp.loop_start, smp.loop_end, stp,
                                   eff * gain_left(pan) // 255, eff * gain_right(pan) // 255)
        return handle

    def playing(self, handle):
        if handle == 0:
            return False
        v = (handle & 255) - 1
        return v < 8 and self.m.voices[v].active and self.user[v]["handle"] == handle

    def stop(self, handle):
        if self.playing(handle):
            self.m.voices[(handle & 255) - 1].active = False

    def stop_all(self):
        for i in range(self.count):
            self.m.voices[self.first + i].active = False
        self.queue = [None] * 16

    def play_in(self, frames, idx, vol, pan, priority, pitch):
        for i in range(16):
            if self.queue[i] is None:
                self.queue[i] = [frames, idx, vol, pan, priority, pitch]
                return True
        return False

    def update(self):
        self.frame_no += 1
        for i in range(16):
            q = self.queue[i]
            if q is None:
                continue
            if q[0] == 0:
                self.queue[i] = None
                self.play(*q[1:])
            else:
                q[0] -= 1


CLOCK = 3546895
TICK_SCALE = 439


class MusicModel:
    """gba::music: a ProTracker sequencer over mixer voices 0..channels-1, step for step."""

    def __init__(self, mixer, mod):
        self.m, self.mod = mixer, mod
        self.channels = mod.channels
        self.playing = False
        self.paused = False
        self.volume = 256
        self.volume16 = 256 << 16
        self.fade_frames = 0
        self.fade_delta = 0
        self.fade_target = 0
        self.sep = 192
        self.ch = [dict(sample=0, period=0, vol=0, fx=0, param=0) for _ in range(8)]

    # voices
    def period_step(self, period):
        return (CLOCK * 65536) // (period * self.m.rate)

    def set_voice_volume(self, c):
        vol8 = (self.ch[c]["vol"] * 255) >> 6
        vol8 = (vol8 * self.volume) >> 8
        far = (vol8 * (256 - self.sep)) >> 8
        if (c & 3) in (0, 3):
            vl, vr = vol8, far
        else:
            vl, vr = far, vol8
        if self.paused:
            vl = vr = 0
        self.m.voices[c].vl, self.m.voices[c].vr = vl, vr

    def update_voice(self, c):
        if self.ch[c]["period"]:
            self.m.voices[c].step = self.period_step(self.ch[c]["period"])
        self.set_voice_volume(c)

    def refresh(self):
        for c in range(self.channels):
            self.update_voice(c)

    def trigger(self, c, offset):
        idx = self.ch[c]["sample"]
        if idx == 0:
            self.m.voices[c].active = False
            return
        s = self.mod.samples[idx - 1]
        if len(s.data) == 0:
            self.m.voices[c].active = False
            return
        self.m.voices[c].start(s.data, len(s.data), s.loop_start, s.loop_end, self.period_step(self.ch[c]["period"]),
                               0, 0, offset)
        self.set_voice_volume(c)

    # sequencer
    def play(self, loop=True):
        self.stop()
        self.speed, self.tempo = 6, 125
        self.order, self.row, self.tick_no, self.acc = 0, 0, 0, 65536
        self.next_order = self.next_row = None
        self.ticks = 0
        self.paused = False
        self.loop = loop
        self.ch = [dict(sample=0, period=0, vol=0, fx=0, param=0) for _ in range(8)]
        self.playing = True

    def stop(self):
        if self.playing:
            for c in range(self.channels):
                self.m.voices[c].active = False
        self.playing = False

    def cell(self, c):
        pat = self.mod.patterns[self.mod.orders[self.order]]
        return pat[self.row][c]

    def row_tick(self):
        for c in range(self.channels):
            period, sample, fx, param = self.cell(c)
            ch = self.ch[c]
            if sample:
                ch["sample"] = sample
                ch["vol"] = self.mod.samples[sample - 1].volume
            if fx == 12:
                ch["vol"] = min(param, 64)
            if fx == 15 and param:
                if param < 32:
                    self.speed = param
                else:
                    self.tempo = param
            if fx == 11:
                self.next_order = param
            if fx == 13:
                self.next_row = (param >> 4) * 10 + (param & 15)
                if self.next_order is None:
                    self.next_order = self.order + 1
            ch["fx"], ch["param"] = fx, param
            if period:
                ch["period"] = period
                self.trigger(c, param * 256 if fx == 9 else 0)
            self.update_voice(c)

    def effect_tick(self):
        for c in range(self.channels):
            ch = self.ch[c]
            fx, param = ch["fx"], ch["param"]
            if fx == 10:
                x, y = param >> 4, param & 15
                if x:
                    ch["vol"] = min(64, ch["vol"] + x)
                else:
                    ch["vol"] = ch["vol"] - y if ch["vol"] > y else 0
            if fx == 1:
                ch["period"] = ch["period"] - param if ch["period"] > 113 + param else 113
            if fx == 2:
                ch["period"] = min(856, ch["period"] + param)
            if fx in (10, 1, 2):
                self.update_voice(c)

    def advance_row(self):
        if self.next_order is not None or self.next_row is not None:
            order = self.next_order if self.next_order is not None else self.order + 1
            row = self.next_row if self.next_row is not None else 0
            self.order, self.row = order, row
            self.next_order = self.next_row = None
        else:
            self.row += 1
            if self.row >= 64:
                self.row = 0
                self.order += 1
        if self.order >= self.mod.song_length:
            if self.loop:
                self.order = self.mod.restart
            else:
                self.stop()
                return
        if self.row >= 64:
            self.row = 0

    def tick(self):
        if self.tick_no == 0:
            self.row_tick()
        else:
            self.effect_tick()
        self.ticks += 1
        self.tick_no += 1
        if self.tick_no >= self.speed:
            self.tick_no = 0
            self.advance_row()

    def set_volume(self, v):
        self.volume, self.volume16, self.fade_frames = v, v << 16, 0
        self.refresh()

    def set_separation(self, sep):
        self.sep = sep
        self.refresh()

    def pause(self, on):
        self.paused = on
        self.refresh()

    def fade_to(self, target, frames):
        if frames == 0:
            self.set_volume(target)
            return
        diff = (target << 16) - self.volume16
        self.fade_delta = diff // frames if diff >= 0 else -((-diff) // frames)
        self.fade_target, self.fade_frames = target, frames

    def update(self):
        if self.fade_frames:
            before = self.volume
            self.fade_frames -= 1
            self.volume16 = self.fade_target << 16 if self.fade_frames == 0 else self.volume16 + self.fade_delta
            self.volume = self.volume16 >> 16
            if self.volume != before:
                self.refresh()
        if not self.playing or self.paused:
            return
        self.acc += self.tempo * TICK_SCALE
        while self.acc >= 65536 and self.playing:
            self.acc -= 65536
            self.tick()


class StreamSource:
    """A streamed bank sample: PCM bytes (signed ints) or ADPCM bytes, `total` samples."""

    def __init__(self, codec, data, total, loop):
        self.codec, self.data, self.total, self.loop = codec, data, total, loop


class FeedModel:
    """gba::feed: the ring buffers that keep streamed voices supplied."""
    RING, CHUNK, LEAD_FRAMES, NONE = 1536, 256, 3, 1 << 32

    def __init__(self, mixer, sfx=None):
        self.m = mixer
        self.sfx = sfx
        self.slots = [None, None]
        self.rings = [[0] * self.RING, [0] * self.RING]

    def alloc(self):
        for i in range(2):
            if self.slots[i] is None:
                return i
        return -1

    def consume(self, stp):
        return ((self.m.n * stp) >> 16) + 1

    def target(self, s):
        return self.consume(self.slots[s]["step"]) * self.LEAD_FRAMES + 32

    def produce(self, s, at, count):
        sl, ring = self.slots[s], self.rings[s]
        done = 0
        while done < count:
            if sl["end"] != self.NONE:
                for k in range(done, count):
                    ring[at + k] = 0
                done = count
            elif sl["src"] >= sl["src_total"]:
                if sl["loop"]:
                    sl["src"] = 0
                    sl["pred"], sl["index"], sl["dpos"] = 0, 0, 0
                else:
                    sl["end"] = sl["fed"] + done
            else:
                chunk = min(count - done, sl["src_total"] - sl["src"])
                if sl["codec"] == "adpcm":
                    from . import adpcm
                    for i in range(chunk):
                        b = sl["data"][sl["dpos"] // 2]
                        nib = (b >> 4) if sl["dpos"] & 1 else (b & 15)
                        sl["pred"], sl["index"] = adpcm._step(sl["pred"], sl["index"], nib)
                        ring[at + done + i] = sl["pred"] >> 8
                        sl["dpos"] += 1
                else:
                    for i in range(chunk):
                        b = sl["data"][sl["src"] + i]
                        ring[at + done + i] = b - 256 if b > 127 else b
                sl["src"] += chunk
                done += chunk
        sl["fed"] += count

    def refill(self, s):
        sl = self.slots[s]
        target = self.target(s)
        while sl["fed"] - sl["played"] < target:
            at = sl["fed"] % self.RING
            count = min(self.CHUNK, self.RING - at)
            if (sl["fed"] - sl["played"]) + count > self.RING - 64:
                return
            self.produce(s, at, count)

    def begin(self, s, voice, handle, src, stp, vl, vr):
        self.slots[s] = dict(voice=voice, handle=handle, codec=src.codec, data=src.data, src_total=src.total,
                             loop=src.loop, src=0, fed=0, played=0, prev=0, end=self.NONE, under=0, step=stp,
                             pred=0, index=0, dpos=0)
        self.refill(s)
        self.m.voices[voice].start(self.rings[s], self.RING, 0, self.RING, stp, vl, vr)

    def update(self):
        for s in range(2):
            sl = self.slots[s]
            if sl is None:
                continue
            v = sl["voice"]
            if not self.m.voices[v].active or self.sfx.user[v]["handle"] != sl["handle"]:
                self.slots[s] = None
                continue
            idx = self.m.voices[v].idx
            moved = idx - sl["prev"] if idx >= sl["prev"] else idx + self.RING - sl["prev"]
            sl["prev"] = idx
            sl["played"] += moved
            if sl["played"] > sl["fed"]:
                sl["under"] += 1
                sl["played"] = sl["fed"]
            if sl["end"] != self.NONE and sl["played"] >= sl["end"]:
                self.m.voices[v].active = False
                self.slots[s] = None
            else:
                self.refill(s)
