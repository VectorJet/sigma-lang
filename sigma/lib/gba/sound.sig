/*
 * gba/sound — the four legacy ("PSG") sound channels and the streamed
 * ("direct sound") channel A.
 *
 *   channel 1, 2  square waves (tone, tone2)        channel 3  programmable
 *   wave (wave_load, wave_play)                     channel 4  noise
 *   direct sound  signed 8-bit PCM streamed by DMA 1 and timer 0 (pcm_*)
 *
 * on[] first; playing[] reports which legacy channels are sounding.
 */

use[gba::regs];
use[gba::irq];

const SOUND1CNT_L: u32 = 67108960; // 0x04000060 sweep
const SOUND1CNT_H: u32 = 67108962; // 0x04000062 duty, envelope
const SOUND1CNT_X: u32 = 67108964; // 0x04000064 frequency, trigger
const SOUNDCNT_L: u32  = 67108992; // 0x04000080 channel volume and routing
const SOUNDCNT_H: u32  = 67108994; // 0x04000082 mixer
const SOUNDCNT_X: u32  = 67108996; // 0x04000084 master enable (low 4 bits: channels playing)
const SOUND2CNT_L: u32 = 67108968; // 0x04000068
const SOUND2CNT_H: u32 = 67108972; // 0x0400006C
const SOUND3CNT_L: u32 = 67108976; // 0x04000070
const SOUND3CNT_H: u32 = 67108978; // 0x04000072
const SOUND3CNT_X: u32 = 67108980; // 0x04000074
const SOUND4CNT_L: u32 = 67108984; // 0x04000078
const SOUND4CNT_H: u32 = 67108988; // 0x0400007C
const WAVE_RAM: u32    = 67109008; // 0x04000090: 16 bytes = 32 four-bit samples
const FIFO_A: u32      = 67109024; // 0x040000A0
const DMA1_SAD: u32    = 67109052; // 0x040000BC
const DMA1_DAD: u32    = 67109056; // 0x040000C0
const DMA1_CNT: u32    = 67109060; // 0x040000C4

// master switch on, all legacy channels to both speakers at full volume
func on[] {
    regs::write16[SOUNDCNT_X, 128];
    regs::write16[SOUNDCNT_L, 65399]; // 0xFF77
    regs::write16[SOUNDCNT_H, 2];     // PSG at 100%
}

func off[] {
    regs::write16[SOUNDCNT_X, 0];
}

// a square-wave note at `hz` (about 64..131072) that fades out over `fade`
// steps of 1/64 s each per volume level (0 = hold... 1..7: faster to slower)
func tone[hz: u32, fade: u16] {
    expr rate: u32 = 2048 - 131072 / hz;
    regs::write16[SOUND1CNT_L, 0];
    // 50% duty, start volume 15, envelope falling, step time `fade`
    regs::write16[SOUND1CNT_H, 61568 | (fade << 8)];   // 0xF080 | fade << 8
    regs::write16[SOUND1CNT_X, 32768 | (rate as u16)]; // trigger
}

// the legacy channels sounding right now: bit 0 = channel 1 .. bit 3 = channel 4
func playing[] return[u16] {
    return regs::read16[SOUNDCNT_X] & 15;
}

// a second square wave, like tone
func tone2[hz: u32, fade: u16] {
    expr rate: u32 = 2048 - 131072 / hz;
    regs::write16[SOUND2CNT_L, 61568 | (fade << 8)];
    regs::write16[SOUND2CNT_H, 32768 | (rate as u16)];
}

// channel 3 plays a 32-sample, 4-bit waveform: `w` holds 16 bytes (two
// samples per byte, high nibble first) read from `at`
func wave_load[at: u32] {
    regs::write16[SOUND3CNT_L, 0]; // play bank 0, so the CPU writes bank 1
    limit[i = 0][i < 8][i += 1] {
        regs::write16[WAVE_RAM + (i as u32) * 2, regs::read16[at + (i as u32) * 2]];
    };
}

// channel 3 at `hz` (about 64..), full volume; load a wave first
func wave_play[hz: u32] {
    expr rate: u32 = 2048 - 131072 / hz;
    regs::write16[SOUND3CNT_L, 64 | 128]; // bank 1, enabled
    regs::write16[SOUND3CNT_H, 8192];     // 100% volume
    regs::write16[SOUND3CNT_X, 32768 | (rate as u16)];
}

func wave_stop[] {
    regs::write16[SOUND3CNT_L, 0];
}

// channel 4 noise: `shift` (0..13) divides the clock (bigger = lower, rumblier),
// `div` (0..7), `narrow` makes the 7-bit pattern (a buzz); fades over `fade` steps
func noise[shift: u16, div: u16, narrow: bool, fade: u16] {
    mut v: u16 = (shift << 4) | div;
    if[narrow] {
        set v = v | 8;
    };
    regs::write16[SOUND4CNT_L, 61440 | (fade << 8)]; // start volume 15, falling
    regs::write16[SOUND4CNT_H, 32768 | v];
}

// fill `n` bytes at `at` (word aligned) with a signed 8-bit square wave of
// `period` samples: PCM test material
func pcm_square[at: u32, n: u32, period: u32] {
    limit[i = 0][i < n as i64][i += 4] {
        mut w: u32 = 0;
        limit[k = 0][k < 4][k += 1] {
            mut b: u32 = 64;
            if[((((i as u32) + (k as u32)) / (period / 2)) & 1) == 1] {
                set b = 192; // -64 as a byte
            };
            set w = w | (b << ((k as u32) * 8));
        };
        regs::write32[at + (i as u32), w];
    };
}

// stream signed 8-bit samples from `at` (word aligned, at least 4 bytes, a
// multiple of 4 long; the stream repeats through the DMA until pcm_stop) at
// `rate` samples per second: timer 0 paces it, DMA 1 refills the FIFO
func pcm_play[at: u32, rate: u32] {
    regs::write16[SOUNDCNT_X, 128];
    regs::write16[SOUNDCNT_L, 65399];
    regs::write16[SOUNDCNT_H, 2822]; // PSG 100%, direct A 100% both sides, timer 0, reset FIFO
    regs::write16[67109120, 0];      // timer 0 off while it is set up
    regs::write16[67109122, 0];
    regs::write32[DMA1_SAD, at];
    regs::write32[DMA1_DAD, FIFO_A];
    // enable | start on FIFO request | repeat | 32-bit | destination fixed
    regs::write32[DMA1_CNT, 3057647616]; // 0xB640 << 16
    regs::write16[67109120, (65536 - 16777216 / rate) as u16];
    regs::write16[67109122, 128];        // timer 0 on
}

func pcm_stop[] {
    regs::write16[DMA1_CNT + 2, 0];
    regs::write16[67109122, 0];
}

/*
 * ── a sound with a known length ─────────────────────────────────────────
 * pcm_play[] streams for ever. pcm_play_n[] also counts the samples: timer 1 is
 * cascaded to timer 0 (one tick per sample) and raises its interrupt after
 * `samples`; call pcm_update[] once per frame to act on it. A sound that is not
 * looping is stopped there (leave some silent samples after the end: the DMA
 * runs on until the next pcm_update[]); a looping one starts again.
 */

const TM1CNT_L: u32   = 67109124; // 0x04000104
const TM1CNT_H: u32   = 67109126; // 0x04000106
const TIMER1_IRQ: u32 = 4;        // IE/IF source of timer 1

mut pcm_at: u32;
mut pcm_rate: u32;
mut pcm_samples: u32;
mut pcm_looping: u32;
mut pcm_seen: u32;
mut pcm_on: u32;

// start `samples` signed 8-bit samples at `at` (word aligned) at `rate` Hz;
// samples is at most 65535
func pcm_play_n[at: u32, rate: u32, samples: u32, looping: bool] {
    set pcm_at      = at;
    set pcm_rate    = rate;
    set pcm_samples = samples;
    set pcm_looping = 0;
    if[looping] {
        set pcm_looping = 1;
    };
    irq::enable[TIMER1_IRQ];
    regs::write16[TM1CNT_H, 0];
    regs::write16[TM1CNT_L, (65536 - samples) as u16];
    set pcm_seen = irq::count[TIMER1_IRQ];
    pcm_play[at, rate];
    regs::write16[TM1CNT_H, 196]; // enable | count timer 0 overflows | interrupt
    set pcm_on = 1;
}

// true while a sound started with pcm_play_n[] is still sounding
func pcm_update[] return[bool] {
    if[pcm_on == 0] {
        return false;
    };
    if[irq::count[TIMER1_IRQ] != pcm_seen] {
        if[pcm_looping != 0] {
            pcm_play_n[pcm_at, pcm_rate, pcm_samples, true];
            return true;
        };
        pcm_stop[];
        regs::write16[TM1CNT_H, 0];
        set pcm_on = 0;
        return false;
    };
    return true;
}
