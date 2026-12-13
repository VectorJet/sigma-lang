"""ProTracker .MOD reader (4, 6 or 8 channel files with the usual 31 samples)."""
import struct

from .image import PackError

CHANNELS = {b"M.K.": 4, b"M!K!": 4, b"FLT4": 4, b"4CHN": 4, b"6CHN": 6, b"8CHN": 8, b"FLT8": 8, b"OCTA": 8, b"CD81": 8}
ROWS = 64


class Sample:
    def __init__(self, name, data, volume, finetune, loop_start, loop_end):
        self.name, self.data = name, data              # data: signed 8-bit ints
        self.volume, self.finetune = volume, finetune
        self.loop_start, self.loop_end = loop_start, loop_end    # in samples; loop_end 0 = does not loop


class Module:
    def __init__(self):
        self.title = ""
        self.channels = 4
        self.song_length = 1
        self.restart = 0
        self.orders = []
        self.patterns = []                              # [pattern][row][channel] = (period, sample, effect, param)
        self.samples = []


def parse(data, name="<mod>"):
    if len(data) < 1084:
        raise PackError("%s: too short for a MOD file" % name)
    sig = bytes(data[1080:1084])
    if sig not in CHANNELS:
        raise PackError("%s: not a 4/6/8 channel ProTracker module (signature %r)" % (name, sig))
    m = Module()
    m.channels = CHANNELS[sig]
    m.title = bytes(data[:20]).split(b"\0")[0].decode("latin-1")
    heads = []
    for i in range(31):
        o = 20 + i * 30
        nm = bytes(data[o:o + 22]).split(b"\0")[0].decode("latin-1")
        ln, fine, vol, ls, ll = struct.unpack(">HBBHH", data[o + 22:o + 30])
        heads.append((nm, ln * 2, fine & 15, min(vol, 64), ls * 2, ll * 2))
    m.song_length = data[950]
    m.restart = data[951] if data[951] < m.song_length else 0
    m.orders = list(data[952:952 + 128])
    if not 1 <= m.song_length <= 128:
        raise PackError("%s: bad song length %d" % (name, m.song_length))
    npat = max(m.orders[:m.song_length]) + 1
    pos = 1084
    cell = m.channels * 4
    for p in range(npat):
        pat = []
        for r in range(ROWS):
            row = []
            for c in range(m.channels):
                b = data[pos:pos + 4]
                pos += 4
                if len(b) < 4:
                    raise PackError("%s: truncated pattern data" % name)
                period = ((b[0] & 15) << 8) | b[1]
                sample = (b[0] & 0xF0) | (b[2] >> 4)
                row.append((period, sample, b[2] & 15, b[3]))
            pat.append(row)
        m.patterns.append(pat)
    for (nm, ln, fine, vol, ls, ll) in heads:
        raw = data[pos:pos + ln]
        pos += ln
        smp = [v - 256 if v > 127 else v for v in raw]
        if ll > 2 and ls < len(smp):
            le = min(len(smp), ls + ll)
            m.samples.append(Sample(nm, smp, vol, fine, ls, le))
        else:
            m.samples.append(Sample(nm, smp, vol, fine, 0, 0))
    return m


def load(path):
    try:
        with open(path, "rb") as f:
            return parse(f.read(), path)
    except OSError as e:
        raise PackError("cannot read %s: %s" % (path, e))


def encode(m):
    """Write a module (used by the tests to build songs)."""
    sig = {4: b"M.K.", 6: b"6CHN", 8: b"8CHN"}[m.channels]
    out = bytearray(m.title.encode("latin-1")[:20].ljust(20, b"\0"))
    for i in range(31):
        s = m.samples[i] if i < len(m.samples) else None
        if s is None:
            out += bytes(22) + struct.pack(">HBBHH", 0, 0, 0, 0, 1)
            continue
        looped = s.loop_end > 0
        out += s.name.encode("latin-1")[:22].ljust(22, b"\0")
        out += struct.pack(">HBBHH", len(s.data) // 2, s.finetune, s.volume, s.loop_start // 2 if looped else 0,
                           (s.loop_end - s.loop_start) // 2 if looped else 1)
    out += bytes([m.song_length, m.restart]) + bytes(m.orders[:128]).ljust(128, b"\0") + sig
    for pat in m.patterns:
        for row in pat:
            for (period, sample, effect, param) in row:
                out += bytes([(sample & 0xF0) | (period >> 8), period & 255, ((sample & 15) << 4) | effect, param])
    for s in m.samples:
        out += bytes(v & 255 for v in s.data)
    return bytes(out)
