# The audio engine

Music, sound effects and long streamed sounds, mixed in software and played through both direct sound
channels: A is the left output, B the right. The hardware driver is separate from everything above it.

| layer | module | what it does |
|---|---|---|
| driver | `gba::mixer` | DMA 1/2 and timer 0 feed the two FIFOs; 8 voices (a sample, a step, a loop, left/right volume) are mixed by an ARM loop (`runtime/gba/mixer.s`, in IWRAM) into double-buffered frames; underrun counting. Knows nothing about notes or effects. |
| streaming | `gba::feed` | ring buffers keeping a mixer voice supplied from ROM: 4-bit ADPCM or 8-bit PCM, any length, two at a time, looping inside a chunk, refilled ahead of the voice, underruns counted, the voice released when the sound ends. |
| music | `gba::music` | a ProTracker sequencer on voices 0..channels-1: speed/tempo, order list, jumps and breaks, volume and period slides, sample offset, fades, pause, stereo separation. |
| effects | `gba::sfx` | effects on the remaining voices: priorities (a sound replaces the weakest, oldest voice it outranks, otherwise it is dropped), pan, volume, pitch, scheduled starts, handles that go stale when a sound ends or is replaced; streamed samples go through `feed`. |
| facade | `gba::audio` | `init` (interrupt-driven) or `init_manual`, `play_music`, `play_sfx`, volumes, `underruns`; `begin`/`end` only with `init_manual`. |

```
use[gba::audio];
use[assets];                        // gba-pack: [[music]] and [[soundbank]]

op audio::init[304, 4];             // samples per frame (18157 Hz), voices kept for the tracker
op audio::play_music[assets::SONG_SONG, true];
limit[1 == 1] {
    op video::wait_vblank[];
    // game logic ...
    expr h: u32 = audio::play_sfx[assets::FX_BANK, assets::FX_BLIP, 255, 128, 2, 256];   // volume, pan, priority, pitch
};
```

The engine runs itself from interrupts, as m4a does in the commercial games (see pokeemerald's
`m4aSoundVSync` / `m4aSoundMain`): `runtime/gba/crt0.s` calls `__gba_audio_vblank` on every vertical
blank (restart the DMA on the frame mixed last) and `__gba_audio_vcount` at scanline 0 (tracker,
effects, streams, then mix the next frame). Scanline 0 rather than the blank itself leaves the whole
vertical blank to the game's VRAM work. A game frame that runs long no longer stalls or garbles the
sound: the mix happens on time regardless. The `audio::` calls take a lock while they change engine
state; an interrupt that lands inside one mixes the voices as they are and leaves the tracker for the
next frame (m4a's `ident` check).

`audio::begin` / `end` / `frame` are kept so older code builds, and do nothing in this mode.
`audio::init_manual` keeps the previous model, where the game loop calls `begin` first thing after
the vertical blank and `end` once a frame; there a long game frame means the hardware replays the
last buffer (counted by `underruns`).

Volumes are 0..255 (music and master 0..256, 256 = unity), pan 0 left .. 128 centre .. 255 right, priority
any number (higher wins), pitch 8.8 fixed point (256 = the recording's own pitch). `audio::fade_music[0, 120]`
fades over two seconds; `audio::set_master_volume`, `set_music_volume`, `set_sfx_volume`, `pause_music`.

## Assets (`gba-pack`)

```toml
[[music]]                      # a ProTracker .mod (4, 6 or 8 channels): patterns, orders and samples
name = "song"                  # -> SONG_SONG, SONG_CHANNELS
source = "music/theme.mod"

[[soundbank]]                  # samples for effects
name = "fx"                    # -> FX_BANK and one constant per sample (FX_BLIP ...)
  [[soundbank.sample]]
  name = "blip"
  source = "sfx/blip.wav"      # PCM WAV, any rate; mixed down to mono 8-bit
  rate = 11025                 # resampled to this (default: the file's, at most 22050)
  loop = [100, 900]            # or true (whole sample); default none
  volume = 255                 # the sample's own level
  [[soundbank.sample]]
  name = "bgm"
  source = "music/loop.wav"
  stream = true                # read from ROM as it plays (any length); loop = true loops the whole
  codec = "adpcm"              # 4-bit IMA ADPCM (streamed samples only); default pcm
```

Samples live in ROM and are read there by the mixer. `gba::music` uses the module's own samples.

## Timing

A frame is 280896 cycles, so the mixer works at the rates where a frame holds a whole number of samples
(5734, 10512, 13379, 18157, 21024, 26758, 31536, 36314, 40137, 42048 Hz; 96..704 samples a frame) and
restarts the DMA and timer on a new buffer every vertical blank: the output cannot drift against the
picture. The tracker's clock is the module's: a tick lasts 2.5/tempo seconds and is advanced by
`tempo * 439 / 65536` per frame, so a module at tempo 125 runs at 50 ticks a second.

Cost: mixing is a few thousand cycles per voice per frame; at 18157 Hz a full 8 voices take about a fifth
of the frame. The accumulators the voices are summed into are in IWRAM (`__gba_mix_acc` in
`runtime/gba/mixer.s`), where the inner loop's read-modify-write of each sample takes one cycle per
access instead of EWRAM's three. The mixer is nearest-neighbour (no interpolation), as is usual on the GBA.

## What owns what

Timer 0, DMA 1 and 2, the sound registers, the VCOUNT interrupt (with `init`), and the `audio_stream`, `audio_mixer`, `audio_sfx`
and `audio_music` regions of `runtime/gba/ewram.json` (0x02018000..0x0201C000: feed rings, mixer
buffers and voices, effect and tracker state). `gba::stream` and `gba::sound`'s PCM path use the same
DMA channels: use them or the engine, not both. The legacy PSG channels (`sound::tone`, `noise` ...) are
independent and can sound alongside the engine.

## Tests

* `tools/tasks/gba-pack.sigs` runs host tests of the MOD importer, the music and sound-bank packers and the
  reference models (`tests/gba/pack/test_audio.py`).
* `tools/tasks/gba.sigs` runs `tests/gba/pack/fixture_audio.py` ROMs in mGBA:
  * **sample exact**: every frame's output buffers (the bytes the DMA delivers to the FIFOs) are logged and
    compared with the Python models in `tools/gba/pack/audiomodel.py` (the ARM mixer; effect allocation and
    scheduling; the sequencer; stream feeding; late-mix recovery);
  * **captured**: the emulator's audio output is recorded through a PulseAudio null sink
    (`tools/gba/capture_audio.sh`) and analysed (`tools/gba/pack/audiocheck.py`): pitch of each channel,
    left/right separation, timing of stops, level after a master-volume change and a fade. Skipped when no
    PulseAudio server is available.

## Not done

Linear interpolation or filtering in the mixer, ProTracker E commands, arpeggio/vibrato/tone portamento,
finetune, other module formats (XM, IT, S3M), reverb.
