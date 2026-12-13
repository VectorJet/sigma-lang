/*
 * gba/stream — long sounds streamed from ROM, 8-bit PCM or 4-bit ADPCM, any length,
 * on both direct-sound channels at once.
 *
 * Direct sound reads a buffer by DMA; to play a sound that does not fit in memory the
 * buffer is refilled as it plays. The classic way, used here: pick a sample rate at which one
 * video frame holds a whole number of samples (the rates below, n samples per frame, a
 * timer period of 280896/n cycles), keep two buffers of n samples, and on every vertical
 * blank restart the DMA and the timer on the buffer that is ready. Meanwhile the main loop
 * decodes (or copies) the next n samples into the other one. Because DMA and timer restart
 * together every frame, the output cannot drift against the picture.
 *
 * There are two voices: voice 0 is direct sound channel A (DMA 1, timer 0), voice 1 is
 * channel B (DMA 2, timer 1), each with its own rate, buffers and ADPCM decoder. Both are
 * mixed by the hardware. (Timer 1 is also what sound::pcm_play_n counts with: do not use that
 * while voice 1 streams.)
 *
 *   stream::start[0, assets::SONG_OFFSET, assets::SONG_SAMPLES, assets::SONG_PER_FRAME,
 *                    assets::SONG_CODEC, assets::SONG_LOOP, assets::ADPCM_STEPS];   // or SONG_play[]
 *   limit[1 == 1] {
 *       video::wait_vblank[];
 *       stream::frame[];           // vblank[] first thing after the blank, then update[]
 *       ...game...
 *   };
 *
 * (The audio engine, gba::audio, mixes any number of sounds in software and also streams through
 * ring buffers; use that, or this, not both: they share the DMA channels and timers.)
 *
 * Rates (Hz, samples per frame): 5734/96  10512/176  13379/224  18157/304  21024/352
 * 26758/448  31536/528  36314/608  40137/672  42048/704. Memory: STREAM_BUFFERS, 2 voices x
 * 2 buffers x 704 bytes, then the voices' state (the `audio_stream` region of the
 * shared EWRAM map, 0x02018000..0x02019000).
 */

use[gba::regs];
use[gba::packed];
use[gba::ewram];

const STREAM_BUFFERS: u32 = ewram::AUDIO_STREAM_START; // 0x02018000
const STATE: u32          = STREAM_BUFFERS + 2816;     // after 2 voices x 2 x 704 buffers = 0x02018B00
const FRAME_CYCLES: u32   = 280896;                    // CPU cycles in one video frame

const PCM: u32   = 0;
const ADPCM: u32 = 1;

const SOUNDCNT_X: u32 = 67108996;
const SOUNDCNT_L: u32 = 67108992;
const SOUNDCNT_H: u32 = 67108994;

// per-voice state: 16 words from STATE + voice * 64
const V_SRC: u32     = 0; // blob offset of the data
const V_SAMPLES: u32 = 1;
const V_N: u32       = 2; // samples per frame
const V_CODEC: u32   = 3;
const V_LOOP: u32    = 4;
const V_STEPS: u32   = 5;  // ADPCM step table offset
const V_POS: u32     = 6;  // samples handed to buffers so far
const V_PLAYING: u32 = 7;  // the buffer sounding now (0 or 1)
const V_READY: u32   = 8;  // a decoded buffer is waiting for the next vertical blank
const V_ACTIVE: u32  = 9;
const V_FLUSH: u32   = 10; // frames still to run after the data ran out
const V_UNDER: u32   = 11; // vertical blanks that found no buffer ready
const V_DECODER: u32 = 12; // 3 words: the ADPCM decoder's state (12, 13, 14)

func vget[v: u32, f: u32] return[u32] {
    return regs::read32[STATE + v * 64 + f * 4];
}

func vput[v: u32, f: u32, x: u32] {
    regs::write32[STATE + v * 64 + f * 4, x];
}

func buffer[v: u32, i: u32] return[u32] {
    return STREAM_BUFFERS + v * 1408 + i * 704;
}

// the DMA channel's and timer's registers of a voice
func dma_cnt[v: u32] return[u32] { return 67109060 + v * 12; } // DMA 1 control, DMA 2 is 12 bytes on
func dma_sad[v: u32] return[u32] { return 67109052 + v * 12; }
func dma_dad[v: u32] return[u32] { return 67109056 + v * 12; }
func fifo[v: u32] return[u32] { return 67109024 + v * 4; }
func tm_l[v: u32] return[u32] { return 67109120 + v * 4; }
func tm_h[v: u32] return[u32] { return 67109122 + v * 4; }

// SOUNDCNT_H bits that belong to a voice: volume 100%, both sides, its timer, FIFO reset
func mix_bits[v: u32] return[u32] {
    if[v == 0] {
        return 2820; // 0x0B04: A: volume 100%, both sides, timer 0, reset the FIFO
    };
    return 61448; // 0xF008: B: volume 100%, both sides, timer 1, reset the FIFO
}

func mix_mask[v: u32] return[u32] {
    if[v == 0] {
        return 3844; // 0x0F04
    };
    return 61448; // 0xF008
}

// Fill buffer i of voice v with the next frame of its sound. A looping sound wraps inside the
// frame (no gap); a sound that ends is padded with silence and the stream stops two frames later.
func fill[v: u32, i: u32] {
    expr dst: u32   = buffer[v, i];
    expr n: u32     = vget[v, V_N];
    mut done: u32   = 0;
    mut ended: bool = false;
    limit[(done < n) && (!ended)] {
        if[vget[v, V_POS] >= vget[v, V_SAMPLES]] {
            if[vget[v, V_LOOP] != 0] {
                vput[v, V_POS, 0];
                packed::adpcm_start_at[STATE + v * 64 + V_DECODER * 4];
            } else {
                set ended = true;
            };
        };
        if[!ended] {
            mut chunk: u32 = n - done;
            expr left: u32 = vget[v, V_SAMPLES] - vget[v, V_POS];
            if[left < chunk] {
                set chunk = left;
            };
            if[vget[v, V_CODEC] == ADPCM] {
                packed::adpcm_run_at[
                    STATE + v * 64 + V_DECODER * 4,
                    vget[v, V_STEPS],
                    vget[v, V_SRC],
                    dst + done,
                    chunk,
                ];
            } else {
                packed::copy[vget[v, V_SRC] + vget[v, V_POS], chunk, dst + done];
            };
            set done = done + chunk;
            vput[v, V_POS, vget[v, V_POS] + chunk];
        };
    };
    if[ended] {
        limit[k = done as i64][k < n as i64][k += 1] {
            regs::write8[dst + (k as u32), 0];
        };
        vput[v, V_FLUSH, 2];
    };
}

// Start voice v (0 or 1) streaming `samples` samples at blob offset `src` (n per frame, see the
// rate table); codec PCM or ADPCM; `steps` is the ADPCM step table's blob offset.
func start[v: u32, src: u32, samples: u32, n: u32, codec: u32, looping: bool, steps: u32] {
    vput[v, V_SRC, src];
    vput[v, V_SAMPLES, samples];
    vput[v, V_N, n];
    vput[v, V_CODEC, codec];
    vput[v, V_LOOP, 0];
    if[looping] {
        vput[v, V_LOOP, 1];
    };
    vput[v, V_STEPS, steps];
    vput[v, V_POS, 0];
    vput[v, V_FLUSH, 0];
    vput[v, V_UNDER, 0];
    packed::adpcm_start_at[STATE + v * 64 + V_DECODER * 4];
    regs::write16[SOUNDCNT_X, 128];
    regs::write16[SOUNDCNT_L, 65399];
    fill[v, 0];
    vput[v, V_PLAYING, 1]; // the first vblank[] flips this to buffer 0
    vput[v, V_READY, 1];
    vput[v, V_ACTIVE, 1];
}

func period[n: u32] return[u32] {
    return FRAME_CYCLES / n;
}

func vblank_voice[v: u32] {
    if[vget[v, V_ACTIVE] == 0] {
        return;
    };
    if[vget[v, V_READY] == 0] {
        // update[] did not run: play the last buffer again
        vput[v, V_UNDER, vget[v, V_UNDER] + 1];
    } else {
        vput[v, V_PLAYING, 1 - vget[v, V_PLAYING]];
        vput[v, V_READY, 0];
    };
    if[vget[v, V_FLUSH] == 1] {
        stop[v];
        return;
    };
    regs::write16[dma_cnt[v] + 2, 0];
    regs::write16[tm_h[v], 0];
    regs::write16[SOUNDCNT_H, ((regs::read16[SOUNDCNT_H] as u32 & (mix_mask[v] ^^ 65535)) | mix_bits[v] | 2) as u16];
    regs::write32[dma_sad[v], buffer[v, vget[v, V_PLAYING]]];
    regs::write32[dma_dad[v], fifo[v]];
    regs::write32[dma_cnt[v], 3057647616]; // enable | FIFO request | repeat | 32 bit | fixed destination
    regs::write16[tm_l[v], (65536 - period[vget[v, V_N]]) as u16];
    regs::write16[tm_h[v], 128];
}

// First thing after the vertical blank begins: restart each active voice's DMA and timer on its next buffer.
func vblank[] {
    vblank_voice[0];
    vblank_voice[1];
}

func update_voice[v: u32] {
    if[(vget[v, V_ACTIVE] == 0) || (vget[v, V_READY] != 0)] {
        return;
    };
    expr idle: u32 = 1 - vget[v, V_PLAYING];
    if[vget[v, V_FLUSH] != 0] {
        vput[v, V_FLUSH, vget[v, V_FLUSH] - 1];
        limit[k = 0][k < vget[v, V_N] as i64][k += 1] {
            regs::write8[buffer[v, idle] + (k as u32), 0];
        };
        vput[v, V_READY, 1];
        return;
    };
    fill[v, idle];
    vput[v, V_READY, 1];
}

// Decode the frame after the one now sounding into each active voice's idle buffer (once per frame, after vblank[]).
func update[] {
    update_voice[0];
    update_voice[1];
}

func stop[v: u32] {
    regs::write16[dma_cnt[v] + 2, 0];
    regs::write16[tm_h[v], 0];
    vput[v, V_ACTIVE, 0];
}

func playing[v: u32] return[bool] { return vget[v, V_ACTIVE] != 0; }
func underruns[v: u32] return[u32] { return vget[v, V_UNDER]; }
func position[v: u32] return[u32] { return vget[v, V_POS]; }

// vblank[] then update[]
func frame[] {
    vblank[];
    update[];
}
