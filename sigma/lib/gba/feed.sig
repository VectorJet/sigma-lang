/*
 * gba/feed — streaming buffer management for long sounds played through the mixer.
 *
 * A streamed sound is a mixer voice that loops over a RING of RAM; this module keeps the ring full
 * ahead of the voice, decoding 4-bit ADPCM or copying 8-bit PCM from ROM a little at a time. Two
 * streams can run at once (two rings of RING bytes). Every frame, before the mixer runs, update[]:
 *
 *   * measures how far the voice has read since the last frame (its position in the ring),
 *   * refills until LEAD frames' worth of samples are ahead of the voice (never over its read
 *     position: the ring never holds more than RING - 64 unread samples),
 *   * counts an underrun if the voice ever read samples that were not there yet,
 *   * restarts a looping sound's decoder at its end, or fills a finishing sound with silence and
 *     releases the stream and its voice once the last real sample has been played.
 *
 * sfx::play starts streams for bank samples marked streamed; the engine (gba::audio) calls
 * update[]. EWRAM `audio_stream` region (0x02018000..0x02019000): slot state, then the rings.
 */

use[gba::mixer];
use[gba::packed];
use[gba::regs];
use[gba::ewram];

const BASE: u32        = ewram::AUDIO_STREAM_START; // 0x02018000
const RING: u32        = 1536;                      // bytes (samples) of a ring
const RING_0: u32      = BASE + 512;                // 0x02018200
const RING_1: u32      = BASE + 2048;               // 0x02018800
const SLOTS: u32       = 2;
const CHUNK: u32       = 256;                       // samples decoded at a time
const LEAD_FRAMES: u32 = 3;
const NONE: u32        = 4294967295;

const PCM: u32   = 0;
const ADPCM: u32 = 1;

// slot words (20 words each)
const F_ACTIVE: u32  = 0;
const F_VOICE: u32   = 1;
const F_HANDLE: u32  = 2;
const F_DATA: u32    = 3; // blob offset of the stream
const F_TOTAL: u32   = 4; // samples (a multiple of 4)
const F_CODEC: u32   = 5;
const F_LOOP: u32    = 6;
const F_STEPS: u32   = 7;  // ADPCM step table
const F_SRC: u32     = 8;  // samples of the source consumed in this pass
const F_FED: u32     = 9;  // samples written to the ring, ever
const F_PLAYED: u32  = 10; // samples the voice has read, ever
const F_PREV: u32    = 11; // the voice's position in the ring at the last update
const F_END: u32     = 12; // `played` value at which a finishing sound is over (NONE: not finishing)
const F_UNDER: u32   = 13;
const F_STEP: u32    = 14; // the voice's step
const F_DECODER: u32 = 16; // 3 words

func get[s: u32, f: u32] return[u32] { return regs::read32[BASE + s * 80 + f * 4]; }
func put[s: u32, f: u32, v: u32] { regs::write32[BASE + s * 80 + f * 4, v]; }

func ring_of[s: u32] return[u32] {
    if[s == 0] {
        return RING_0;
    };
    return RING_1;
}

func init[] {
    limit[s = 0][s < 2][s += 1] {
        put[s as u32, F_ACTIVE, 0];
    };
}

// a free slot, or -1
func alloc[] return[i32] {
    limit[s = 0][s < 2][s += 1] {
        if[get[s as u32, F_ACTIVE] == 0] {
            return s as i32;
        };
    };
    return 0 - 1;
}

func consume_per_frame[stp: u32] return[u32] {
    return (((mixer::samples_per_frame[] as i64) * (stp as i64)) >> 16) as u32 + 1;
}

func lead_target[s: u32] return[u32] {
    return consume_per_frame[get[s, F_STEP]] * LEAD_FRAMES + 32;
}

// Write the next `count` samples (count <= the room before the ring's end) at ring position `at`. A
// looping sound restarts inside the chunk (no gap); a finishing sound is padded with silence.
func produce[s: u32, at: u32, count: u32] {
    expr dst: u32 = ring_of[s] + at;
    mut done: u32 = 0;
    limit[done < count] {
        if[get[s, F_END] != NONE] {
            limit[k = done as i64][k < count as i64][k += 1] {
                regs::write8[dst + (k as u32), 0];
            };
            set done = count;
        } else {
            if[get[s, F_SRC] >= get[s, F_TOTAL]] {
                if[get[s, F_LOOP] != 0] {
                    put[s, F_SRC, 0];
                    packed::adpcm_start_at[BASE + s * 80 + F_DECODER * 4];
                } else {
                    put[s, F_END, get[s, F_FED] + done]; // `played` reaches this when the last real sample is out
                };
            } else {
                mut chunk: u32 = count - done;
                if[get[s, F_TOTAL] - get[s, F_SRC] < chunk] {
                    set chunk = get[s, F_TOTAL] - get[s, F_SRC];
                };
                if[get[s, F_CODEC] == ADPCM] {
                    packed::adpcm_run_at[
                        BASE + s * 80 + F_DECODER * 4,
                        get[s, F_STEPS],
                        get[s, F_DATA],
                        dst + done,
                        chunk,
                    ];
                } else {
                    packed::copy[get[s, F_DATA] + get[s, F_SRC], chunk, dst + done];
                };
                put[s, F_SRC, get[s, F_SRC] + chunk];
                set done = done + chunk;
            };
        };
    };
    put[s, F_FED, get[s, F_FED] + count];
}

// keep the ring filled up to the lead
func refill[s: u32] {
    expr target: u32 = lead_target[s];
    limit[get[s, F_FED] - get[s, F_PLAYED] < target] {
        expr at: u32   = get[s, F_FED] % RING;
        mut count: u32 = CHUNK;
        if[RING - at < count] {
            set count = RING - at;
        };
        if[(get[s, F_FED] - get[s, F_PLAYED]) + count > RING - 64] {
            return;
        };
        produce[s, at, count];
        if[(get[s, F_END] != NONE) && (get[s, F_FED] - get[s, F_PLAYED] >= target)] {
            return;
        };
    };
}

// Start slot s on mixer voice `voice` (owned by `handle`): `samples` samples of PCM or ADPCM at blob
// offset `data` (`steps`: the ADPCM step table), played at step `stp` with volumes vl, vr.
func begin[
    s: u32,
    voice: u32,
    handle: u32,
    data: u32,
    samples: u32,
    codec: u32,
    looping: bool,
    steps: u32,
    stp: u32,
    vl: u32,
    vr: u32,
] {
    put[s, F_VOICE, voice];
    put[s, F_HANDLE, handle];
    put[s, F_DATA, data];
    put[s, F_TOTAL, samples];
    put[s, F_CODEC, codec];
    put[s, F_LOOP, 0];
    if[looping] {
        put[s, F_LOOP, 1];
    };
    put[s, F_STEPS, steps];
    put[s, F_SRC, 0];
    put[s, F_FED, 0];
    put[s, F_PLAYED, 0];
    put[s, F_PREV, 0];
    put[s, F_END, NONE];
    put[s, F_UNDER, 0];
    put[s, F_STEP, stp];
    packed::adpcm_start_at[BASE + s * 80 + F_DECODER * 4];
    refill[s];
    mixer::start_voice[voice, ring_of[s], RING, 0, RING, stp, vl, vr];
    put[s, F_ACTIVE, 1];
}

// the slot streaming into `voice` for `handle`, or -1
func slot_of[voice: u32, handle: u32] return[i32] {
    limit[s = 0][s < 2][s += 1] {
        if[(get[s as u32, F_ACTIVE] != 0) && (get[s as u32, F_VOICE] == voice) && (get[s as u32, F_HANDLE] == handle)] {
            return s as i32;
        };
    };
    return 0 - 1;
}

func release[s: u32] {
    put[s, F_ACTIVE, 0];
}

// Once a frame, before mixer::mix[].
func update[] {
    limit[si = 0][si < 2][si += 1] {
        expr s: u32 = si as u32;
        if[get[s, F_ACTIVE] != 0] {
            expr v: u32 = get[s, F_VOICE];
            if[(!mixer::voice_active[v]) || (mixer::voice_user[v, 0] != get[s, F_HANDLE])] {
                release[s]; // stopped or replaced
            } else {
                expr idx: u32  = mixer::voice_position[v];
                expr prev: u32 = get[s, F_PREV];
                mut moved: u32 = 0;
                if[idx >= prev] {
                    set moved = idx - prev;
                } else {
                    set moved = idx + RING - prev;
                };
                put[s, F_PREV, idx];
                put[s, F_PLAYED, get[s, F_PLAYED] + moved];
                if[get[s, F_PLAYED] > get[s, F_FED]] {
                    // the voice read samples that were not written yet: count it, and carry on from here
                    put[s, F_UNDER, get[s, F_UNDER] + 1];
                    put[s, F_PLAYED, get[s, F_FED]];
                };
                if[(get[s, F_END] != NONE) && (get[s, F_PLAYED] >= get[s, F_END])] {
                    mixer::stop_voice[v];
                    release[s];
                } else {
                    refill[s];
                };
            };
        };
    };
}

func underruns[s: u32] return[u32] { return get[s, F_UNDER]; }
func fed[s: u32] return[u32] { return get[s, F_FED]; }
func played[s: u32] return[u32] { return get[s, F_PLAYED]; }
func active[s: u32] return[bool] { return get[s, F_ACTIVE] != 0; }
