/*
 * gba/audio — the game audio engine: one place to start music and effects.
 *
 * The layers, bottom up:
 *   gba::mixer  the hardware driver: DMA 1/2 + timer 0 feed direct sound A (left) and B (right)
 *                    from a software mixer of 8 voices (ARM inner loop). Knows nothing of music.
 *   gba::feed   ring buffers that stream long PCM/ADPCM sounds from ROM through mixer voices.
 *   gba::music  a ProTracker sequencer on voices 0..channels-1.
 *   gba::sfx    sound effects on the remaining voices: priorities, replacement, a schedule.
 *   gba::audio  this module: set-up, the per-frame work, volumes.
 *
 *   audio::init[304, 4];                          // samples per frame, voices kept for music
 *   audio::play_music[assets::SONG_SONG, true];
 *   limit[1 == 1] {
 *       video::wait_vblank[];
 *       ... game: audio::play_sfx[...] ...
 *   };
 *
 * The engine runs itself from interrupts, the way m4a does in the GBA games (pokeemerald's
 * m4aSoundVSync / m4aSoundMain): the vertical-blank interrupt restarts the sound DMA on the buffer
 * mixed last frame, and the scanline-0 (VCOUNT) interrupt runs the tracker, effects and streams and
 * mixes the next frame. A slow game frame therefore never stalls or garbles the sound, and the game
 * has the whole vertical blank for its own VRAM work. runtime/gba/crt0.s calls __gba_audio_vblank[] and
 * __gba_audio_vcount[] below, by their symbols (gba.audio.NAME). The references are weak, for programs
 * with no audio, so renaming one here only makes the game silent.
 *
 * The functions here take a lock while they change engine state (like m4a's ident check): if the
 * interrupt lands inside one, it mixes the voices as they are and leaves the tracker for next frame.
 *
 * begin[] / end[] / frame[] are kept for older code and do nothing while the interrupts drive the
 * engine. init_manual[] instead leaves the engine to the game loop: then call begin[] first thing
 * after the vertical blank and end[] once a frame, as before.
 *
 * The engine owns timer 0 and DMA 1 and 2, the VCOUNT interrupt, and the audio_stream/audio_mixer/
 * audio_sfx/audio_music regions of the shared EWRAM map (0x02018000..0x0201C000).
 */

use[gba::mixer];
use[gba::feed];
use[gba::music];
use[gba::sfx];
use[gba::regs];

const REG_DISPSTAT: u32        = 67108868; // 0x04000004
const REG_IE: u32              = 67109376; // 0x04000200
const DISPSTAT_VCOUNT_IRQ: u16 = 32;       // bit 5; the line to match is bits 8..15 (0 here)
const IE_VCOUNT: u16           = 4;

mut music_voices: u32;
mut irq_driven: bool;
mut lock_depth: u32;

func set_up[n: u32, voices_for_music: u32] {
    set irq_driven = false;
    set lock_depth = 0;
    mixer::init[n];
    feed::init[];
    music::init[];
    sfx::init[voices_for_music, 8 - voices_for_music];
    set music_voices = voices_for_music;
}

// n samples per frame (see gba::mixer for the rates), the first `music_voices` voices for the
// tracker (its channel count at most), the rest for effects. From here on the engine runs from
// interrupts.
func init[n: u32, voices_for_music: u32] {
    set_up[n, voices_for_music];
    mixer::mix[]; // a first frame for the first restart
    // VCOUNT interrupt at scanline 0 (vblank stays enabled: crt0 set it)
    regs::write16[REG_DISPSTAT, (regs::read16[REG_DISPSTAT] & 255) | DISPSTAT_VCOUNT_IRQ];
    regs::write16[REG_IE, regs::read16[REG_IE] | IE_VCOUNT];
    set irq_driven = true;
}

// like init, but the game loop drives the engine with begin[] and end[]
func init_manual[n: u32, voices_for_music: u32] {
    set_up[n, voices_for_music];
}

// ── the interrupt side (called by runtime/gba/crt0.s) ──────────────────

// vertical blank: restart the DMA on the frame mixed last (m4aSoundVSync)
export func __gba_audio_vblank[] {
    if[irq_driven] {
        mixer::vblank[];
    };
}

// scanline 0: sequencer, effects, streams, then mix the next frame (m4aSoundMain)
export func __gba_audio_vcount[] {
    if[!irq_driven] {
        return;
    };
    if[lock_depth == 0] {
        music::update[];
        sfx::update[];
        feed::update[];
    };
    mixer::mix[];
}

func lock[] { set lock_depth = lock_depth + 1; }
func unlock[] { set lock_depth = lock_depth - 1; }

// ── the game-loop side (only with init_manual) ──────────────────────────

// first thing after the vertical blank
func begin[] {
    if[!irq_driven] {
        mixer::vblank[];
    };
}

// once a frame, after the game's own audio calls
func end[] {
    if[!irq_driven] {
        music::update[];
        sfx::update[];
        feed::update[];
        mixer::mix[];
    };
}

func frame[] {
    begin[];
    end[];
}

func shutdown[] {
    lock[];
    regs::write16[REG_IE, regs::read16[REG_IE] & (IE_VCOUNT ^^ 65535)];
    set irq_driven = false;
    music::stop[];
    sfx::stop_all[];
    mixer::stop_all[];
    unlock[];
}

// ── music ───────────────────────────────────────────────────────────────

func play_music[song: u32, looping: bool] { lock[]; music::play[song, looping]; unlock[]; }
func stop_music[] { lock[]; music::stop[]; unlock[]; }
func pause_music[on: bool] { lock[]; music::pause[on]; unlock[]; }
func music_playing[] return[bool] { return music::playing[]; }
func set_music_volume[v: u32] { lock[]; music::set_volume[v]; unlock[]; }
func fade_music[target: u32, frames: u32] { lock[]; music::fade_to[target, frames]; unlock[]; }

// ── effects ─────────────────────────────────────────────────────────────

func play_sfx[bank: u32, idx: u32, vol: u32, pan: u32, priority: u32, pitch: u32] return[u32] {
    lock[];
    expr h: u32 = sfx::play[bank, idx, vol, pan, priority, pitch];
    unlock[];
    return h;
}

func play_sfx_in[frames: u32, bank: u32, idx: u32, vol: u32, pan: u32, priority: u32, pitch: u32] return[bool] {
    lock[];
    expr ok: bool = sfx::play_in[frames, bank, idx, vol, pan, priority, pitch];
    unlock[];
    return ok;
}

func stop_sfx[handle: u32] { lock[]; sfx::stop[handle]; unlock[]; }
func sfx_playing[handle: u32] return[bool] { return sfx::playing[handle]; }
func stop_all_sfx[] { lock[]; sfx::stop_all[]; unlock[]; }
func set_sfx_volume[v: u32] { lock[]; sfx::set_volume[v]; unlock[]; }

// ── everything ──────────────────────────────────────────────────────────

// output gain for all sound: 256 = unity
func set_master_volume[v: u32] { mixer::set_master[v]; }

// frames the mixer was late for (the hardware replayed old buffers), and streams that ran dry
func underruns[] return[u32] {
    return mixer::underruns[] + feed::underruns[0] + feed::underruns[1];
}
