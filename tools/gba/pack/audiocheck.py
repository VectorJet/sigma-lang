"""Analysis of audio recorded from the emulator (tools/gba/capture_audio.sh): 48000 Hz, stereo, s16.

The emulator runs in real time, but when the recording starts relative to the ROM is not known, so
tests find the first sound (`onset`) and measure relative to it.
"""
import numpy as np

RATE = 48000


def load(path):
    raw = np.fromfile(path, dtype="<i2")
    if len(raw) % 2:
        raw = raw[:-1]
    st = raw.reshape(-1, 2).astype(np.float64)
    return st[:, 0], st[:, 1]


def onset(ch, threshold=800, window=240):
    """Seconds until the signal first rises above `threshold` (peak of a 5 ms window); None if never."""
    a = np.abs(ch)
    n = len(a) // window
    if n == 0:
        return None
    peaks = a[:n * window].reshape(n, window).max(axis=1)
    hit = np.nonzero(peaks > threshold)[0]
    return None if len(hit) == 0 else hit[0] * window / RATE


def segment(ch, t0, t1):
    return ch[int(t0 * RATE):int(t1 * RATE)]


def peak_freq(x, lo=40.0, hi=8000.0):
    """(frequency, magnitude) of the strongest spectral peak, with parabolic interpolation."""
    if len(x) < 1024:
        return 0.0, 0.0
    w = np.hanning(len(x))
    spec = np.abs(np.fft.rfft((x - x.mean()) * w))
    freqs = np.fft.rfftfreq(len(x), 1.0 / RATE)
    band = (freqs >= lo) & (freqs <= hi)
    k = np.argmax(np.where(band, spec, 0))
    if 0 < k < len(spec) - 1:
        a, b, c = np.log(spec[k - 1] + 1e-9), np.log(spec[k] + 1e-9), np.log(spec[k + 1] + 1e-9)
        d = 0.5 * (a - c) / (a - 2 * b + c) if (a - 2 * b + c) != 0 else 0.0
    else:
        d = 0.0
    return (k + d) * RATE / len(x), spec[k]


def band_energy(x, f, width=0.04):
    """Spectral magnitude within +-width*f of f (relative band), for telling channels apart."""
    if len(x) < 1024:
        return 0.0
    w = np.hanning(len(x))
    spec = np.abs(np.fft.rfft((x - x.mean()) * w))
    freqs = np.fft.rfftfreq(len(x), 1.0 / RATE)
    m = (freqs >= f * (1 - width)) & (freqs <= f * (1 + width))
    return float(spec[m].max()) if m.any() else 0.0


def rms(x):
    return float(np.sqrt(np.mean(np.square(x)))) if len(x) else 0.0
