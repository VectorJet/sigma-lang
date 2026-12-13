/*
 * gba/mixer — the audio hardware driver and a software mixer: the bottom layer of the audio engine.
 *
 * Output timing: timer 0 runs for good (started in init[]) and is never restarted. Each vertical blank the DMA
 * is restarted on the buffer pair that was mixed last frame, without resetting the FIFOs (a reset drops the
 * output to silence for a sample: a click 60 times a second). A frame is a whole number of 16-sample FIFO
 * refills (every rate below), and the timer pops exactly that many samples, so the bytes the old DMA run
 * fetched ahead are exactly the ones the new run does not need -- provided the restart always lands at the same
 * point of the 16-sample refill cycle. Timer 1 (cascaded from timer 0) counts samples, so vblank[] waits for
 * that point (at most 16 samples) instead of depending on interrupt latency.
 *
 * Both direct sound channels are used as a stereo pair: channel A (DMA 1) is the left output, channel
 * B (DMA 2) the right, both paced by timer 0. Every video frame the mixer produces n samples for each
 * side (n = 304 at 18157 Hz by default; rates where a frame holds a whole number of samples, so that
 * restarting the DMA and the timer on every vertical blank cannot drift), into one of two buffer pairs
 * while the other is being played.
 *
 * A voice is a sample (signed 8-bit PCM at any address: ROM or RAM) played at a pitch (a step through the
 * sample, 16.16), with a loop and left/right volumes. The inner loop is ARM code (runtime/gba/mixer.s,
 * in IWRAM). This module knows nothing about notes, music or effects: those are above it
 * (gba::music, gba::sfx, gba::audio).
 *
 *   mixer::init[304];                                   // samples per frame (see RATES)
 *   mixer::start_voice[0, sample, length, 0, 0, mixer::native_step[8000], 255, 255];
 *   limit[1 == 1] {
 *       video::wait_vblank[];
 *       mixer::vblank[];        // first thing after the vertical blank: restart DMA + timer
 *       mixer::mix[];           // then mix the next frame (once per frame)
 *   };
 *
 * Rates (Hz / samples per frame): 5734/96 10512/176 13379/224 18157/304 21024/352 26758/448 31536/528
 * 36314/608 40137/672 42048/704. Timer 0 and DMA 1, 2 belong to the mixer while it runs.
 * EWRAM: the `audio_mixer` region of the shared map, 0x02019000..0x0201B000 (voices, state and the
 * DMA output buffers; the accumulators are in IWRAM).
 */

use[gba::regs];
use[gba::ewram];

const BASE: u32        = ewram::AUDIO_MIXER_START; // 0x02019000
const VOICES: u32      = 8;
const VOICE_BYTES: u32 = 64;
const STATE: u32       = BASE + 512;   // engine state words
// The accumulators (704 x s16 each) are in IWRAM: see acc_l[] / acc_r[].
const BUF_A: u32        = BASE + 3840; // 2 x 704 bytes (left)
const BUF_B: u32        = BASE + 5248; // 2 x 704 bytes (right)
const FRAME_CYCLES: u32 = 280896;

const FLAG_ACTIVE: u32 = 1;
const FLAG_LOOP: u32   = 2;

// voice record words
const V_DATA: u32   = 0;
const V_END: u32    = 1;
const V_LSTART: u32 = 2;
const V_FLAGS: u32  = 3;
const V_IDX: u32    = 4;
const V_FRAC: u32   = 5;
const V_STEP: u32   = 6;
const V_VOL_L: u32  = 7;
const V_VOL_R: u32  = 8;
const V_USER: u32   = 9; // free for the layers above: 9..15

// state words
const S_N: u32       = 0;
const S_PLAYING: u32 = 1;
const S_READY: u32   = 2;
const S_UNDER: u32   = 3;
const S_FRAMES: u32  = 4; // frames mixed
const S_MASTER: u32  = 5; // gain, 256 = unity
const S_ACTIVE: u32  = 6;
const S_RATE: u32    = 7;
const S_IDLE: u32    = 8; // buffer pair the last mix() filled

const SOUNDCNT_X: u32    = 67108996;
const SOUNDCNT_L: u32    = 67108992;
const SOUNDCNT_H: u32    = 67108994;
const DMA1_SAD: u32      = 67109052;
const DMA1_DAD: u32      = 67109056;
const DMA1_CNT: u32      = 67109060;
const DMA2_SAD: u32      = 67109064;
const DMA2_DAD: u32      = 67109068;
const DMA2_CNT: u32      = 67109072;
const FIFO_A: u32        = 67109024;
const FIFO_B: u32        = 67109028;
const TM0_L: u32         = 67109120;
const TM0_H: u32         = 67109122;
const TM1_L: u32         = 67109124;
const TM1_H: u32         = 67109126;
const RESTART_PHASE: u32 = 1; // samples played (mod 16) at which the DMA is restarted

// A on the left only, B on the right only, volume 100%, FIFO reset, PSG 100%
const MIX_CONTROL: u32 = 39438; // 0x9A0E
const MIX_RUN: u32     = 4622;  // 0x120E: the same without the FIFO reset bits

foreign "C" {
    func __gba_mix_voice[acc_l: u32, acc_r: u32, n: u32, voice: u32];
    func __gba_mix_out[acc: u32, out: u32, n: u32, gain: u32];
    func __gba_mix_acc[] return[u32];
}

#[unsafe_ffi]
func acc_l[] return[u32] { return __gba_mix_acc[]; }
func acc_r[] return[u32] { return acc_l[] + 1408; }

func sget[f: u32] return[u32] { return regs::read32[STATE + f * 4]; }
func sput[f: u32, v: u32] { regs::write32[STATE + f * 4, v]; }

func voice_addr[v: u32] return[u32] { return BASE + v * VOICE_BYTES; }
func vget[v: u32, f: u32] return[u32] { return regs::read32[BASE + v * VOICE_BYTES + f * 4]; }
func vput[v: u32, f: u32, x: u32] { regs::write32[BASE + v * VOICE_BYTES + f * 4, x]; }

// the output buffers of pair i (0 or 1)
func buf_a[i: u32] return[u32] { return BUF_A + i * 704; }
func buf_b[i: u32] return[u32] { return BUF_B + i * 704; }

// samples per frame -> sample rate (the timer period is a whole number of cycles)
func rate_of[n: u32] return[u32] {
    return 16777216 / (FRAME_CYCLES / n);
}

func rate[] return[u32] { return sget[S_RATE]; }
func samples_per_frame[] return[u32] { return sget[S_N]; }

// the step (16.16 samples per output sample) that plays a sample recorded at `sample_hz` at its own pitch
func native_step[sample_hz: u32] return[u32] {
    return (((sample_hz as i64) * 65536) / (sget[S_RATE] as i64)) as u32;
}

// ... and at `pitch_hz` when the sample's own pitch is `base_hz` (a 440 Hz recording played at 660 Hz)
func pitched_step[sample_hz: u32, pitch_hz: u32, base_hz: u32] return[u32] {
    return ((native_step[sample_hz] as i64) * (pitch_hz as i64) / (base_hz as i64)) as u32;
}

// ── setup ───────────────────────────────────────────────────────────────

// Prepare the mixer for n samples a frame (96, 176, 224, 304, 352, 448, 528, 608, 672 or 704). Silent
// until voices start; call vblank[] and mix[] every frame from then on.
func init[n: u32] {
    sput[S_N, n];
    sput[S_RATE, rate_of[n]];
    sput[S_PLAYING, 1];
    sput[S_READY, 1];
    sput[S_UNDER, 0];
    sput[S_FRAMES, 0];
    sput[S_MASTER, 256];
    sput[S_ACTIVE, 1];
    limit[v = 0][v < 8][v += 1] {
        vput[v as u32, V_FLAGS, 0];
    };
    limit[i = 0][i < 1408][i += 4] {
        regs::write32[acc_l[] + (i as u32), 0];
        regs::write32[acc_r[] + (i as u32), 0];
        regs::write32[BUF_A + (i as u32), 0];
        regs::write32[BUF_B + (i as u32), 0];
    };
    regs::write16[SOUNDCNT_X, 128];
    regs::write16[SOUNDCNT_L, 65399];
    regs::write16[SOUNDCNT_H, MIX_CONTROL as u16]; // reset both FIFOs, once
    // timer 0 paces the samples and keeps running; timer 1 counts its overflows (the samples played)
    regs::write16[TM0_H, 0];
    regs::write16[TM1_H, 0];
    regs::write16[TM1_L, 0];
    regs::write16[TM1_H, 132]; // enable | count-up (cascade)
    regs::write16[TM0_L, (65536 - FRAME_CYCLES / n) as u16];
    regs::write16[TM0_H, 128];
}

func stop_all[] {
    regs::write16[DMA1_CNT + 2, 0];
    regs::write16[DMA2_CNT + 2, 0];
    regs::write16[TM0_H, 0];
    regs::write16[TM1_H, 0];
    sput[S_ACTIVE, 0];
}

// ── voices ──────────────────────────────────────────────────────────────

// Start voice v on the sample at `data` (`length` samples). loop_end 0: plays once; otherwise it loops
// between loop_start and loop_end (samples). `step` is 16.16 samples per output sample; vol_l/vol_r 0..255.
func start_voice[v: u32, data: u32, length: u32, loop_start: u32, loop_end: u32, stp: u32, vol_l: u32, vol_r: u32] {
    vput[v, V_FLAGS, 0];
    vput[v, V_DATA, data];
    vput[v, V_IDX, 0];
    vput[v, V_FRAC, 0];
    vput[v, V_STEP, stp];
    vput[v, V_VOL_L, vol_l];
    vput[v, V_VOL_R, vol_r];
    if[(loop_end > loop_start) && (loop_end <= length)] {
        vput[v, V_END, loop_end];
        vput[v, V_LSTART, loop_start];
        vput[v, V_FLAGS, FLAG_ACTIVE | FLAG_LOOP];
    } else {
        vput[v, V_END, length];
        vput[v, V_LSTART, 0];
        vput[v, V_FLAGS, FLAG_ACTIVE];
    };
}

// like start_voice but starting `offset` samples into the sample
func start_voice_at[
    v: u32,
    data: u32,
    length: u32,
    loop_start: u32,
    loop_end: u32,
    stp: u32,
    vol_l: u32,
    vol_r: u32,
    offset: u32,
] {
    start_voice[v, data, length, loop_start, loop_end, stp, vol_l, vol_r];
    if[offset < vget[v, V_END]] {
        vput[v, V_IDX, offset];
    } else {
        vput[v, V_FLAGS, 0];
    };
}

func stop_voice[v: u32] {
    vput[v, V_FLAGS, vget[v, V_FLAGS] & (FLAG_ACTIVE ^^ 4294967295)];
}

func voice_active[v: u32] return[bool] { return (vget[v, V_FLAGS] & FLAG_ACTIVE) != 0; }
func voice_position[v: u32] return[u32] { return vget[v, V_IDX]; }
func set_step[v: u32, stp: u32] { vput[v, V_STEP, stp]; }
func set_volume[v: u32, vol_l: u32, vol_r: u32] {
    vput[v, V_VOL_L, vol_l];
    vput[v, V_VOL_R, vol_r];
}

func voice_user[v: u32, i: u32] return[u32] { return vget[v, V_USER + i]; }
func set_voice_user[v: u32, i: u32, x: u32] { vput[v, V_USER + i, x]; }

// output gain for everything: 256 = unity, 0 = silence
func set_master[gain: u32] { sput[S_MASTER, gain]; }
func master[] return[u32] { return sget[S_MASTER]; }

// ── the frame ───────────────────────────────────────────────────────────

// First thing after the vertical blank starts: restart the DMA and the timer on the buffer pair that
// is ready (the one mix[] filled during the last frame).
func vblank[] {
    if[sget[S_ACTIVE] == 0] {
        return;
    };
    if[sget[S_READY] == 0] {
        sput[S_UNDER, sget[S_UNDER] + 1]; // mix[] was late: play the last buffers again
    } else {
        sput[S_PLAYING, 1 - sget[S_PLAYING]];
        sput[S_READY, 0];
    };
    expr p: u32 = sget[S_PLAYING];
    // wait for the restart point of the 16-sample refill cycle (the bound only guards a stopped timer)
    limit[w = 0][((regs::read16[TM1_L] as u32) & 15) != RESTART_PHASE && w < 6000][w += 1] {};
    regs::write16[DMA1_CNT + 2, 0];
    regs::write16[DMA2_CNT + 2, 0];
    regs::write16[SOUNDCNT_H, MIX_RUN as u16];
    regs::write32[DMA1_SAD, buf_a[p]];
    regs::write32[DMA1_DAD, FIFO_A];
    regs::write32[DMA1_CNT, 3057647616]; // enable | FIFO request | repeat | 32 bit | fixed destination
    regs::write32[DMA2_SAD, buf_b[p]];
    regs::write32[DMA2_DAD, FIFO_B];
    regs::write32[DMA2_CNT, 3057647616];
}

// Mix every active voice into the idle buffer pair (once per frame, after vblank[]).
#[unsafe_ffi]
func mix[] {
    if[(sget[S_ACTIVE] == 0) || (sget[S_READY] != 0)] {
        return;
    };
    expr n: u32    = sget[S_N];
    expr idle: u32 = 1 - sget[S_PLAYING];
    expr al: u32   = acc_l[];
    expr ar: u32   = acc_r[];
    limit[v = 0][v < 8][v += 1] {
        __gba_mix_voice[al, ar, n, voice_addr[v as u32]];
    };
    __gba_mix_out[al, buf_a[idle], n, sget[S_MASTER]];
    __gba_mix_out[ar, buf_b[idle], n, sget[S_MASTER]];
    sput[S_IDLE, idle];
    sput[S_FRAMES, sget[S_FRAMES] + 1];
    sput[S_READY, 1];
}

// vblank[] then mix[]
func frame[] {
    vblank[];
    mix[];
}

func underruns[] return[u32] { return sget[S_UNDER]; }
func frames_mixed[] return[u32] { return sget[S_FRAMES]; }
// the buffers mix[] filled last: left and right (n bytes each)
func last_left[] return[u32] { return buf_a[sget[S_IDLE]]; }
func last_right[] return[u32] { return buf_b[sget[S_IDLE]]; }
