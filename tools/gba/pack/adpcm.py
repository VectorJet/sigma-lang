"""IMA ADPCM (4 bits per sample, mono) for GBA streams.

The decoder is what gba::packed runs on the GBA (adpcm_run); this module is its
reference and the encoder. Predictor and step index start at 0; nibbles are stored low
first; a decoded sample is the 16-bit predictor shifted right by 8 (signed 8-bit PCM,
what the sound hardware takes).
"""

STEPS = [7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45, 50, 55, 60, 66,
         73, 80, 88, 97, 107, 118, 130, 143, 157, 173, 190, 209, 230, 253, 279, 307, 337, 371, 408,
         449, 494, 544, 598, 658, 724, 796, 876, 963, 1060, 1166, 1282, 1411, 1552, 1707, 1878, 2066,
         2272, 2499, 2749, 3024, 3327, 3660, 4026, 4428, 4871, 5358, 5894, 6484, 7132, 7845, 8630,
         9493, 10442, 11487, 12635, 13899, 15289, 16818, 18500, 20350, 22385, 24623, 27086, 29794, 32767]


def _step(pred, index, nib):
    step = STEPS[index]
    diff = step >> 3
    if nib & 1:
        diff += step >> 2
    if nib & 2:
        diff += step >> 1
    if nib & 4:
        diff += step
    pred = pred - diff if nib & 8 else pred + diff
    pred = max(-32768, min(32767, pred))
    index += -1 if (nib & 7) < 4 else 2 * ((nib & 7) - 3)
    return pred, max(0, min(88, index))


def encode(samples):
    """16-bit samples -> ADPCM bytes (padded to a multiple of 4)."""
    pred = index = 0
    nibs = []
    for s in samples:
        step = STEPS[index]
        delta = s - pred
        nib = 8 if delta < 0 else 0
        delta = abs(delta)
        if delta >= step:
            nib |= 4
            delta -= step
        if delta >= step >> 1:
            nib |= 2
            delta -= step >> 1
        if delta >= step >> 2:
            nib |= 1
        nibs.append(nib)
        pred, index = _step(pred, index, nib)
    if len(nibs) % 2:
        nibs.append(0)
    out = bytearray(nibs[i] | (nibs[i + 1] << 4) for i in range(0, len(nibs), 2))
    out += bytes((-len(out)) % 4)
    return bytes(out)


def decode(data, count):
    """ADPCM bytes -> `count` signed 8-bit samples (as ints)."""
    pred = index = 0
    out = []
    for i in range(count):
        b = data[i // 2]
        nib = (b >> 4) if i & 1 else (b & 15)
        pred, index = _step(pred, index, nib)
        out.append(pred >> 8)
    return out


def steps_blob():
    return b"".join(v.to_bytes(2, "little") for v in STEPS)
