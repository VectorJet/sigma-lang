/*
 * gba/sfx — sound effects: voices, priorities and scheduling, above gba::mixer.
 *
 * Effects play on the mixer voices from FIRST up to FIRST + COUNT (by default 4..7; the music
 * sequencer has 0..3). A sound is a sample from a sample bank packed by gba-pack (`[[soundbank]]`):
 *
 *   expr h: u32 = sfx::play[assets::FX_BANK, assets::FX_BLIP, 255, 128, 2, 256];   // volume, pan, priority, pitch
 *   sfx::play_in[30, assets::FX_BANK, assets::FX_BOOM, 200, 64, 5, 256];         // half a second from now
 *
 * When every voice is busy the sound with the lowest priority (and, among equals, the oldest) is
 * replaced if the new one has at least its priority; otherwise the new sound is dropped (play returns 0).
 * Volumes are 0..255, pan 0 (left) .. 128 (centre) .. 255 (right), pitch is 8.8 fixed point (256 = the
 * sample's own pitch, 512 an octave up). update[] runs once a frame (gba::audio does it).
 */

use[gba::mixer];
use[gba::feed];
use[gba::packed];
use[gba::regs];
use[gba::ewram];

const BASE: u32      = ewram::AUDIO_SFX_START; // 0x0201B000: globals, then the schedule
const QUEUE: u32     = BASE + 128;             // 16 entries of 8 words
const QUEUE_LEN: u32 = 16;

// globals
const G_FIRST: u32   = 0;
const G_COUNT: u32   = 1;
const G_GEN: u32     = 2; // handle generation counter
const G_FRAME: u32   = 3;
const G_VOLUME: u32  = 4; // sfx volume, 256 = unity
const G_DROPPED: u32 = 5; // sounds that found no voice
const G_STOLEN: u32  = 6; // sounds that replaced another

// per-voice user words (mixer voice record words 9..)
const U_HANDLE: u32   = 0;
const U_PRIORITY: u32 = 1;
const U_START: u32    = 2; // frame the sound began
const U_SAMPLE: u32   = 3; // bank offset
const U_INDEX: u32    = 4;

// sample table: a bank is two words (the count, the ADPCM step table's blob offset), then 6 words per sample
const S_DATA: u32       = 0;
const S_LENGTH: u32     = 1;
const S_LOOP_START: u32 = 2;
const S_LOOP_END: u32   = 3;
const S_RATE: u32       = 4;
const S_INFO: u32       = 5; // default volume | flags << 8 | base pitch Hz << 16
const FLAG_STREAM: u32  = 1; // flags: the sample is streamed from ROM through feed
const FLAG_ADPCM: u32   = 2;

func gget[f: u32] return[u32] { return regs::read32[BASE + f * 4]; }
func gput[f: u32, v: u32] { regs::write32[BASE + f * 4, v]; }

// the voices effects may use
func init[first: u32, count: u32] {
    gput[G_FIRST, first];
    gput[G_COUNT, count];
    gput[G_GEN, 1];
    gput[G_FRAME, 0];
    gput[G_VOLUME, 256];
    gput[G_DROPPED, 0];
    gput[G_STOLEN, 0];
    limit[i = 0][i < 16][i += 1] {
        regs::write32[QUEUE + (i as u32) * 32 + 28, 0];
    };
    limit[v = 0][v < 8][v += 1] {
        mixer::set_voice_user[v as u32, U_HANDLE, 0];
    };
}

func sample_word[bank: u32, idx: u32, f: u32] return[u32] {
    return packed::table32[bank + 8, idx * 6 + f];
}

func sample_count[bank: u32] return[u32] {
    return packed::table32[bank, 0];
}

func set_volume[v: u32] { gput[G_VOLUME, v]; }
func volume[] return[u32] { return gget[G_VOLUME]; }

// left and right gain (0..255) of a pan position
func gain_left[pan: u32] return[u32] {
    expr g: u32 = 2 * (255 - pan);
    if[g > 255] {
        return 255;
    };
    return g;
}

func gain_right[pan: u32] return[u32] {
    expr g: u32 = 2 * pan;
    if[g > 255] {
        return 255;
    };
    return g;
}

// the effective volume of a sound: requested volume x the sample's own x the sfx volume
func effective[vol: u32, def: u32] return[u32] {
    return ((vol * def) / 255 * gget[G_VOLUME]) >> 8;
}

// the voice a sound with `priority` may use, or -1: a free one, else the weakest/oldest it outranks
func pick_voice[priority: u32] return[i32] {
    expr first: u32 = gget[G_FIRST];
    expr count: u32 = gget[G_COUNT];
    limit[i = 0][i < count as i64][i += 1] {
        if[!mixer::voice_active[first + (i as u32)]] {
            return (first + (i as u32)) as i32;
        };
    };
    mut best: i32          = 0 - 1;
    mut best_priority: u32 = 0;
    mut best_start: u32    = 0;
    limit[i = 0][i < count as i64][i += 1] {
        expr v: u32 = first + (i as u32);
        expr p: u32 = mixer::voice_user[v, U_PRIORITY];
        expr s: u32 = mixer::voice_user[v, U_START];
        if[(best < 0) || (p < best_priority) || ((p == best_priority) && (s < best_start))] {
            set best          = v as i32;
            set best_priority = p;
            set best_start    = s;
        };
    };
    if[(best >= 0) && (priority >= best_priority)] {
        gput[G_STOLEN, gget[G_STOLEN] + 1];
        return best;
    };
    return 0 - 1;
}

// Play sample `idx` of the bank at blob offset `bank`. Returns a handle (nonzero), or 0 when it was dropped
// (no voice it outranks, or, for a streamed sample, both streams busy).
func play[bank: u32, idx: u32, vol: u32, pan: u32, priority: u32, pitch: u32] return[u32] {
    expr info: u32      = sample_word[bank, idx, S_INFO];
    expr streamed: bool = ((info >> 8) & FLAG_STREAM) != 0;
    mut slot: i32       = 0 - 1;
    if[streamed] {
        set slot = feed::alloc[];
        if[slot < 0] {
            gput[G_DROPPED, gget[G_DROPPED] + 1];
            return 0;
        };
    };
    expr v: i32 = pick_voice[priority];
    if[v < 0] {
        gput[G_DROPPED, gget[G_DROPPED] + 1];
        return 0;
    };
    expr vu: u32   = v as u32;
    expr eff: u32  = effective[vol, info & 255];
    expr rate: u32 = sample_word[bank, idx, S_RATE];
    expr stp: u32  = ((mixer::native_step[rate] as i64) * (pitch as i64) / 256) as u32;
    expr gen: u32  = gget[G_GEN];
    gput[G_GEN, gen + 1];
    expr handle: u32 = (gen << 8) | (vu + 1);
    mixer::set_voice_user[vu, U_HANDLE, handle];
    if[streamed] {
        feed::begin[
            slot as u32,
            vu,
            handle,
            sample_word[bank, idx, S_DATA],
            sample_word[bank, idx, S_LENGTH],
            (info >> 9) & 1,
            sample_word[bank, idx, S_LOOP_END] != 0,
            packed::table32[bank, 1],
            stp,
            eff * gain_left[pan] / 255,
            eff * gain_right[pan] / 255,
        ];
    } else {
        mixer::start_voice[
            vu,
            packed::blob[] + sample_word[bank, idx, S_DATA],
            sample_word[bank, idx, S_LENGTH],
            sample_word[bank, idx, S_LOOP_START],
            sample_word[bank, idx, S_LOOP_END],
            stp,
            eff * gain_left[pan] / 255,
            eff * gain_right[pan] / 255,
        ];
    };
    mixer::set_voice_user[vu, U_PRIORITY, priority];
    mixer::set_voice_user[vu, U_START, gget[G_FRAME]];
    mixer::set_voice_user[vu, U_SAMPLE, bank];
    mixer::set_voice_user[vu, U_INDEX, idx];
    return handle;
}

// is the sound of this handle still sounding?
func playing[handle: u32] return[bool] {
    if[handle == 0] {
        return false;
    };
    expr v: u32 = (handle & 255) - 1;
    if[v >= 8] {
        return false;
    };
    return mixer::voice_active[v] && (mixer::voice_user[v, U_HANDLE] == handle);
}

func stop[handle: u32] {
    if[playing[handle]] {
        mixer::stop_voice[(handle & 255) - 1];
    };
}

func stop_all[] {
    expr first: u32 = gget[G_FIRST];
    limit[i = 0][i < gget[G_COUNT] as i64][i += 1] {
        mixer::stop_voice[first + (i as u32)];
    };
    limit[i = 0][i < 16][i += 1] {
        regs::write32[QUEUE + (i as u32) * 32 + 28, 0];
    };
}

// how many effect voices are sounding
func active_count[] return[u32] {
    mut n: u32      = 0;
    expr first: u32 = gget[G_FIRST];
    limit[i = 0][i < gget[G_COUNT] as i64][i += 1] {
        if[mixer::voice_active[first + (i as u32)]] {
            set n = n + 1;
        };
    };
    return n;
}

func dropped[] return[u32] { return gget[G_DROPPED]; }
func stolen[] return[u32] { return gget[G_STOLEN]; }

// Schedule a sound `frames` video frames from now (0: at the next update[]). Returns false if the
// schedule (16 entries) is full.
func play_in[frames: u32, bank: u32, idx: u32, vol: u32, pan: u32, priority: u32, pitch: u32] return[bool] {
    limit[i = 0][i < 16][i += 1] {
        expr q: u32 = QUEUE + (i as u32) * 32;
        if[regs::read32[q + 28] == 0] {
            regs::write32[q, frames];
            regs::write32[q + 4, bank];
            regs::write32[q + 8, idx];
            regs::write32[q + 12, vol];
            regs::write32[q + 16, pan];
            regs::write32[q + 20, priority];
            regs::write32[q + 24, pitch];
            regs::write32[q + 28, 1];
            return true;
        };
    };
    return false;
}

// Once per frame, before the mixer runs: fire the scheduled sounds that are due.
func update[] {
    gput[G_FRAME, gget[G_FRAME] + 1];
    limit[i = 0][i < 16][i += 1] {
        expr q: u32 = QUEUE + (i as u32) * 32;
        if[regs::read32[q + 28] != 0] {
            if[regs::read32[q] == 0] {
                regs::write32[q + 28, 0];
                play[
                    regs::read32[q + 4],
                    regs::read32[q + 8],
                    regs::read32[q + 12],
                    regs::read32[q + 16],
                    regs::read32[q + 20],
                    regs::read32[q + 24],
                ];
            } else {
                regs::write32[q, regs::read32[q] - 1];
            };
        };
    };
}
