/*
 * gba/music — a tracker sequencer above gba::mixer: plays ProTracker modules (gba-pack's
 * `[[music]]`, from a .mod file).
 *
 *   music::play[assets::SONG_SONG, true];          // loop
 *   music::fade_to[0, 120];                        // fade out over two seconds
 *   music::update[];                               // once a frame (gba::audio does it)
 *
 * The module's channels are mixer voices 0..channels-1, panned Amiga fashion (channels 0 and 3 left,
 * 1 and 2 right, `set_separation` 0..256 says how hard). Timing follows the module: a row is `speed`
 * ticks, a tick lasts 2.5 / tempo seconds, and the sequencer advances by tempo * 439 / 65536 ticks a
 * frame (50 ticks a second at the default tempo of 125, 59.7275 frames a second).
 *
 * Effects: C set volume, F set speed (< 32) or tempo, B position jump, D pattern break, A volume
 * slide, 1 and 2 period slides, 9 sample offset. Others (arpeggio, vibrato, tone portamento, E commands)
 * are ignored. Pitch comes straight from the Amiga period, nearest-neighbour resampled by the mixer;
 * finetune is ignored.
 */

use[gba::mixer];
use[gba::packed];
use[gba::regs];
use[gba::ewram];
use[bits_of, s32_of from gba::packed];

const BASE: u32       = ewram::AUDIO_MUSIC_START; // 0x0201B800: song state, then 8 channels
const CHANNELS: u32   = BASE + 256;               // 8 x 8 words
const CLOCK: u32      = 3546895;                  // Amiga (PAL) sample clock
const TICK_SCALE: u32 = 439;                      // 65536 * 2 / 5 / 59.7275, per beat per minute

// song state words
const G_SONG: u32        = 0; // blob offset of the song, 0 = none
const G_PLAYING: u32     = 1;
const G_PAUSED: u32      = 2;
const G_ORDER: u32       = 3;
const G_ROW: u32         = 4;
const G_TICK: u32        = 5;
const G_SPEED: u32       = 6;
const G_TEMPO: u32       = 7;
const G_ACC: u32         = 8; // tick accumulator, 16.16
const G_NEXT_ORDER: u32  = 9; // 65535 = none
const G_NEXT_ROW: u32    = 10;
const G_LOOP: u32        = 11;
const G_VOLUME: u32      = 12; // 0..256
const G_VOLUME16: u32    = 13; // 16.16
const G_FADE_FRAMES: u32 = 14;
const G_FADE_DELTA: u32  = 15; // per frame, 16.16, two's complement
const G_FADE_TARGET: u32 = 16;
const G_SEPARATION: u32  = 17;
const G_CHANNELS: u32    = 18;
const G_LENGTH: u32      = 19; // orders
const G_RESTART: u32     = 20;
const G_ORDERS: u32      = 21; // blob offsets of the tables
const G_PATTERNS: u32    = 22;
const G_SAMPLES: u32     = 23;
const G_TICKS: u32       = 24; // ticks processed since play[]

// channel words
const C_SAMPLE: u32 = 0;
const C_PERIOD: u32 = 1;
const C_VOLUME: u32 = 2; // 0..64
const C_EFFECT: u32 = 3;
const C_PARAM: u32  = 4;

const NONE: u32 = 65535;

func gget[f: u32] return[u32] { return regs::read32[BASE + f * 4]; }
func gput[f: u32, v: u32] { regs::write32[BASE + f * 4, v]; }
func cget[c: u32, f: u32] return[u32] { return regs::read32[CHANNELS + c * 32 + f * 4]; }
func cput[c: u32, f: u32, v: u32] { regs::write32[CHANNELS + c * 32 + f * 4, v]; }

func sample_word[idx: u32, f: u32] return[u32] {
    return packed::table32[gget[G_SAMPLES], idx * 5 + f];
}

// ── voices ──────────────────────────────────────────────────────────────

// the volumes of channel c's voice from its volume, the music volume and the separation
func set_voice_volume[c: u32] {
    mut vol8: u32 = (cget[c, C_VOLUME] * 255) >> 6;
    set vol8      = (vol8 * gget[G_VOLUME]) >> 8;
    expr far: u32 = (vol8 * (256 - gget[G_SEPARATION])) >> 8;
    mut vl: u32   = far;
    mut vr: u32   = vol8;
    if[(c & 3) == 0 || (c & 3) == 3] {
        set vl = vol8;
        set vr = far;
    };
    if[gget[G_PAUSED] != 0] {
        set vl = 0;
        set vr = 0;
    };
    mixer::set_volume[c, vl, vr];
}

func period_step[period: u32] return[u32] {
    return (((CLOCK as i64) * 65536) / ((period as i64) * (mixer::rate[] as i64))) as u32;
}

func update_voice[c: u32] {
    if[cget[c, C_PERIOD] != 0] {
        mixer::set_step[c, period_step[cget[c, C_PERIOD]]];
    };
    set_voice_volume[c];
}

func refresh_voices[] {
    limit[c = 0][c < gget[G_CHANNELS] as i64][c += 1] {
        update_voice[c as u32];
    };
}

// start channel c's sample from `offset`
func trigger[c: u32, offset: u32] {
    expr idx: u32 = cget[c, C_SAMPLE];
    if[idx == 0] {
        mixer::stop_voice[c];
        return;
    };
    expr s: u32      = idx - 1;
    expr length: u32 = sample_word[s, 1];
    if[length == 0] {
        mixer::stop_voice[c];
        return;
    };
    mixer::start_voice_at[
        c,
        packed::blob[] + sample_word[s, 0],
        length,
        sample_word[s, 2],
        sample_word[s, 3],
        period_step[cget[c, C_PERIOD]],
        0,
        0,
        offset,
    ];
    set_voice_volume[c];
}

// ── the sequencer ───────────────────────────────────────────────────────

// the four bytes of the cell of channel c in the current row
func cell_byte[c: u32, i: u32] return[u32] {
    expr order: u32 = regs::read8[packed::blob[] + gget[G_ORDERS] + gget[G_ORDER]] as u32;
    expr n: u32     = gget[G_CHANNELS];
    return regs::read8[packed::blob[] + gget[G_PATTERNS] + ((order * 64 + gget[G_ROW]) * n + c) * 4 + i] as u32;
}

func row_tick[] {
    limit[ci = 0][ci < gget[G_CHANNELS] as i64][ci += 1] {
        expr c: u32      = ci as u32;
        expr b0: u32     = cell_byte[c, 0];
        expr b1: u32     = cell_byte[c, 1];
        expr b2: u32     = cell_byte[c, 2];
        expr param: u32  = cell_byte[c, 3];
        expr period: u32 = ((b0 & 15) << 8) | b1;
        expr sample: u32 = (b0 & 240) | (b2 >> 4);
        expr fx: u32     = b2 & 15;
        if[sample != 0] {
            cput[c, C_SAMPLE, sample];
            cput[c, C_VOLUME, sample_word[sample - 1, 4] & 255];
        };
        if[fx == 12] {
            mut v: u32 = param;
            if[v > 64] {
                set v = 64;
            };
            cput[c, C_VOLUME, v];
        };
        if[fx == 15 && param != 0] {
            if[param < 32] {
                gput[G_SPEED, param];
            } else {
                gput[G_TEMPO, param];
            };
        };
        if[fx == 11] {
            gput[G_NEXT_ORDER, param];
        };
        if[fx == 13] {
            gput[G_NEXT_ROW, (param >> 4) * 10 + (param & 15)];
            if[gget[G_NEXT_ORDER] == NONE] {
                gput[G_NEXT_ORDER, gget[G_ORDER] + 1];
            };
        };
        cput[c, C_EFFECT, fx];
        cput[c, C_PARAM, param];
        if[period != 0] {
            cput[c, C_PERIOD, period];
            mut offset: u32 = 0;
            if[fx == 9] {
                set offset = param * 256;
            };
            trigger[c, offset];
        };
        update_voice[c];
    };
}

func effect_tick[] {
    limit[ci = 0][ci < gget[G_CHANNELS] as i64][ci += 1] {
        expr c: u32     = ci as u32;
        expr fx: u32    = cget[c, C_EFFECT];
        expr param: u32 = cget[c, C_PARAM];
        if[fx == 10] {
            expr x: u32 = param >> 4;
            expr y: u32 = param & 15;
            mut v: u32  = cget[c, C_VOLUME];
            if[x != 0] {
                set v = v + x;
            } else {
                if[v <= y] {
                    set v = 0;
                } else {
                    set v = v - y;
                };
            };
            if[v > 64] { set v = 64; };
            cput[c, C_VOLUME, v];
        };
        if[fx == 1] {
            mut p: u32 = cget[c, C_PERIOD];
            if[p > 113 + param] {
                set p = p - param;
            } else {
                set p = 113;
            };
            cput[c, C_PERIOD, p];
        };
        if[fx == 2] {
            mut p: u32 = cget[c, C_PERIOD] + param;
            if[p > 856] {
                set p = 856;
            };
            cput[c, C_PERIOD, p];
        };
        if[(fx == 10) || (fx == 1) || (fx == 2)] {
            update_voice[c];
        };
    };
}

func advance_row[] {
    if[(gget[G_NEXT_ORDER] != NONE) || (gget[G_NEXT_ROW] != NONE)] {
        mut order: u32 = gget[G_ORDER] + 1;
        if[gget[G_NEXT_ORDER] != NONE] {
            set order = gget[G_NEXT_ORDER];
        };
        mut row: u32 = 0;
        if[gget[G_NEXT_ROW] != NONE] {
            set row = gget[G_NEXT_ROW];
        };
        gput[G_ORDER, order];
        gput[G_ROW, row];
        gput[G_NEXT_ORDER, NONE];
        gput[G_NEXT_ROW, NONE];
    } else {
        gput[G_ROW, gget[G_ROW] + 1];
        if[gget[G_ROW] >= 64] {
            gput[G_ROW, 0];
            gput[G_ORDER, gget[G_ORDER] + 1];
        };
    };
    if[gget[G_ORDER] >= gget[G_LENGTH]] {
        if[gget[G_LOOP] == 0] {
            stop[];
            return;
        };
        gput[G_ORDER, gget[G_RESTART]];
    };
    if[gget[G_ROW] >= 64] {
        gput[G_ROW, 0];
    };
}

func tick[] {
    if[gget[G_TICK] == 0] {
        row_tick[];
    } else {
        effect_tick[];
    };
    gput[G_TICKS, gget[G_TICKS] + 1];
    gput[G_TICK, gget[G_TICK] + 1];
    if[gget[G_TICK] >= gget[G_SPEED]] {
        gput[G_TICK, 0];
        advance_row[];
    };
}

// ── control ─────────────────────────────────────────────────────────────

// Start the song at blob offset `song` (the generated <NAME>_SONG), looping or not.
func play[song: u32, looping: bool] {
    stop[];
    gput[G_SONG, song];
    gput[G_CHANNELS, packed::table32[song, 0]];
    gput[G_LENGTH, packed::table32[song, 2]];
    gput[G_RESTART, packed::table32[song, 3]];
    gput[G_SPEED, packed::table32[song, 4]];
    gput[G_TEMPO, packed::table32[song, 5]];
    gput[G_ORDERS, packed::table32[song, 8]];
    gput[G_PATTERNS, packed::table32[song, 9]];
    gput[G_SAMPLES, packed::table32[song, 10]];
    gput[G_ORDER, 0];
    gput[G_ROW, 0];
    gput[G_TICK, 0];
    gput[G_ACC, 65536];
    gput[G_NEXT_ORDER, NONE];
    gput[G_NEXT_ROW, NONE];
    gput[G_TICKS, 0];
    gput[G_PAUSED, 0];
    gput[G_LOOP, 0];
    if[looping] {
        gput[G_LOOP, 1];
    };
    limit[c = 0][c < 8][c += 1] {
        cput[c as u32, C_SAMPLE, 0];
        cput[c as u32, C_PERIOD, 0];
        cput[c as u32, C_VOLUME, 0];
        cput[c as u32, C_EFFECT, 0];
        cput[c as u32, C_PARAM, 0];
    };
    gput[G_PLAYING, 1];
}

// Silence the song (its voices stop at once).
func stop[] {
    if[gget[G_PLAYING] != 0] {
        limit[c = 0][c < gget[G_CHANNELS] as i64][c += 1] {
            mixer::stop_voice[c as u32];
        };
    };
    gput[G_PLAYING, 0];
}

// Set up the sequencer's defaults (volume 256, separation 192) and clear it. Call once.
func init[] {
    gput[G_PLAYING, 0];
    gput[G_SONG, 0];
    gput[G_CHANNELS, 0];
    gput[G_PAUSED, 0];
    gput[G_VOLUME, 256];
    gput[G_VOLUME16, 16777216];
    gput[G_FADE_FRAMES, 0];
    gput[G_SEPARATION, 192];
}

func pause[on: bool] {
    gput[G_PAUSED, 0];
    if[on] {
        gput[G_PAUSED, 1];
    };
    refresh_voices[];
}

func playing[] return[bool] { return gget[G_PLAYING] != 0; }
func order[] return[u32] { return gget[G_ORDER]; }
func row[] return[u32] { return gget[G_ROW]; }
func ticks[] return[u32] { return gget[G_TICKS]; }
func tempo[] return[u32] { return gget[G_TEMPO]; }
func speed[] return[u32] { return gget[G_SPEED]; }
func volume[] return[u32] { return gget[G_VOLUME]; }

// how hard the channels are panned: 256 hard left/right, 0 mono
func set_separation[sep: u32] {
    gput[G_SEPARATION, sep];
    refresh_voices[];
}

// music volume 0..256 at once
func set_volume[v: u32] {
    gput[G_VOLUME, v];
    gput[G_VOLUME16, v << 16];
    gput[G_FADE_FRAMES, 0];
    refresh_voices[];
}

// move the music volume to `target` over `frames` frames
func fade_to[target: u32, frames: u32] {
    if[frames == 0] {
        set_volume[target];
        return;
    };
    expr cur: i32  = s32_of[gget[G_VOLUME16]];
    expr diff: i32 = ((target << 16) as i32) - cur;
    mut delta: i32 = 0;
    if[diff >= 0] {
        set delta = (diff as u32 / frames) as i32;
    } else {
        set delta = 0 - ((((0 - diff) as u32) / frames) as i32);
    };
    gput[G_FADE_DELTA, bits_of[delta]];
    gput[G_FADE_TARGET, target];
    gput[G_FADE_FRAMES, frames];
}

// Once a frame, after the mixer's vblank[] and before its mix[].
func update[] {
    if[gget[G_FADE_FRAMES] != 0] {
        expr before: u32 = gget[G_VOLUME];
        gput[G_FADE_FRAMES, gget[G_FADE_FRAMES] - 1];
        if[gget[G_FADE_FRAMES] == 0] {
            gput[G_VOLUME16, gget[G_FADE_TARGET] << 16];
        } else {
            gput[G_VOLUME16, bits_of[s32_of[gget[G_VOLUME16]] + s32_of[gget[G_FADE_DELTA]]]];
        };
        gput[G_VOLUME, (s32_of[gget[G_VOLUME16]] >> 16) as u32];
        if[gget[G_VOLUME] != before] {
            refresh_voices[];
        };
    };
    if[(gget[G_PLAYING] == 0) || (gget[G_PAUSED] != 0)] {
        return;
    };
    gput[G_ACC, gget[G_ACC] + gget[G_TEMPO] * TICK_SCALE];
    limit[(gget[G_ACC] >= 65536) && (gget[G_PLAYING] != 0)] {
        gput[G_ACC, gget[G_ACC] - 65536];
        tick[];
    };
}
