/*
 * examples/apps/tracker_synth.sig
 * A tracker score brought to life with Sigma: brass, harmony, bass, drums and reverb.
 *
 * The score is an original march in G major (intro, A A B A, coda), written
 * for this example. The synthesizer needs no external libraries: every
 * sample is computed here and written out as a WAV file.
 *
 * Build: build/sigc --build build.sig tracker_synth_aarch64
 * Run:   ./build/sigma/aarch64/tracker_synth
 * Writes a 44.1 kHz, 16-bit stereo WAV in the current directory.
 */

use[std::core::math];
use[std::alloc::heap];
use[alloc_slice, free_slice from std::alloc::allocator];
use[fill from std::core::slices];
use[std::fs::file];
use[std::fs::error];
use[std::io];

// Tempo and output format.
const SAMPLE_RATE: i64  = 44100;
const BPM: f64          = 140.0;
const BEAT_SECONDS: f64 = 60.0 / BPM;
const PI: f64           = 3.141592653589793;

// The six lanes in the audio buffer.
const LEAD: i64        = 0;
const HARMONY: i64     = 1;
const BASS: i64        = 2;
const DRUMS: i64       = 3;
const LEFT_ECHO: i64   = 4;
const RIGHT_ECHO: i64  = 5;
const TRACK_COUNT: i64 = 6;

// A voice chooses its waveform; its samples go to the matching lane.
const BRASS: i64        = LEAD;
const WARM_HARMONY: i64 = HARMONY;
const PLUCKED_BASS: i64 = BASS;

// Percussion voices.
const KICK: i64  = 0;
const SNARE: i64 = 1;
const CRASH: i64 = 2;

// MIDI pitches. Keeping note names in the score makes it readable.
const D2: i64  = 38;
const E2: i64  = 40;
const G2: i64  = 43;
const A2: i64  = 45;
const B2: i64  = 47;
const C3: i64  = 48;
const D3: i64  = 50;
const E3: i64  = 52;
const Fs3: i64 = 54;
const G3: i64  = 55;
const A3: i64  = 57;
const B3: i64  = 59;
const C4: i64  = 60;
const D4: i64  = 62;
const E4: i64  = 64;
const Fs4: i64 = 66;
const G4: i64  = 67;
const A4: i64  = 69;
const B4: i64  = 71;
const C5: i64  = 72;
const D5: i64  = 74;
const E5: i64  = 76;
const Fs5: i64 = 78;
const G5: i64  = 79;

store NoteEvent {
    tick:    i64; // Sixteenth-note position within the phrase.
    pitch:   i64; // MIDI note number.
    length:  i64; // Duration in sixteenth notes.
    grace:   bool;
    triplet: bool;
    soft:    bool;
}

store Chord {
    beat:  i64;
    root:  i64;
    fifth: i64;
    walk:  i64;
}

// Note constructors keep articulation out of the score data.
func note[tick: i64, pitch: i64, length: i64] return[NoteEvent] {
    return NoteEvent[tick = tick, pitch = pitch, length = length, grace = false, triplet = false, soft = false];
}

func grace_note[tick: i64, pitch: i64] return[NoteEvent] {
    return NoteEvent[tick = tick, pitch = pitch, length = 1, grace = true, triplet = false, soft = false];
}

func triplet_note[tick: i64, pitch: i64, length: i64] return[NoteEvent] {
    return NoteEvent[tick = tick, pitch = pitch, length = length, grace = false, triplet = true, soft = false];
}

func soft_note[tick: i64, pitch: i64, length: i64] return[NoteEvent] {
    return NoteEvent[tick = tick, pitch = pitch, length = length, grace = false, triplet = false, soft = true];
}

func soft_triplet_note[tick: i64, pitch: i64, length: i64] return[NoteEvent] {
    return NoteEvent[tick = tick, pitch = pitch, length = length, grace = false, triplet = true, soft = true];
}

// The score: one bar is 16 ticks, one beat is four ticks.

// Intro Lead: a rising call, two bars.
const INTRO_LEAD: array[NoteEvent, 12] = [
    note[0, G4, 2],
    note[2, B4, 2],
    note[4, D5, 2],
    note[6, G5, 2],
    note[8, Fs5, 2],
    note[10, E5, 2],
    note[12, D5, 4],
    note[16, C5, 2],
    note[18, D5, 2],
    note[20, E5, 2],
    note[22, Fs5, 2],
    note[24, G5, 8],
];

// Intro Harmony.
const INTRO_HARMONY: array[NoteEvent, 4] = [
    note[0, B3, 8],
    note[8, D4, 8],
    note[16, A3, 8],
    note[24, D4, 8],
];

// Theme A Lead: four bars, played three times.
const THEME_A_LEAD: array[NoteEvent, 21] = [
    note[0, D5, 4],
    note[4, B4, 2],
    note[6, C5, 2],
    note[8, D5, 4],
    note[12, G5, 4],
    note[16, Fs5, 2],
    note[18, E5, 2],
    note[20, D5, 2],
    note[22, C5, 2],
    note[24, B4, 8],
    note[32, C5, 4],
    note[36, A4, 2],
    note[38, B4, 2],
    note[40, C5, 4],
    grace_note[44, Fs5],
    note[44, E5, 4],
    note[48, D5, 2],
    note[50, C5, 2],
    note[52, B4, 2],
    note[54, A4, 2],
    note[56, G4, 8],
];

// Theme A Harmony.
const THEME_A_HARMONY: array[NoteEvent, 8] = [
    note[0, B4, 8],
    note[8, G4, 8],
    note[16, D4, 8],
    note[24, G4, 8],
    note[32, E4, 8],
    note[40, A4, 8],
    note[48, Fs4, 8],
    note[56, B3, 8],
];

// Theme B Lead: the minor-key bridge, ending on a triplet turn.
const THEME_B_LEAD: array[NoteEvent, 16] = [
    note[0, E5, 6],
    note[6, D5, 2],
    note[8, C5, 4],
    note[12, B4, 4],
    note[16, A4, 4],
    note[20, B4, 2],
    note[22, C5, 2],
    note[24, B4, 8],
    note[32, C5, 6],
    note[38, B4, 2],
    note[40, A4, 4],
    note[44, G4, 4],
    note[48, Fs4, 4],
    note[52, A4, 4],
    triplet_note[56, D5, 2],
    triplet_note[59, C5, 2],
];

// Theme B Harmony.
const THEME_B_HARMONY: array[NoteEvent, 9] = [
    note[0, G4, 8],
    note[8, E4, 8],
    note[16, C4, 8],
    note[24, E4, 8],
    note[32, E4, 8],
    note[40, C4, 8],
    note[48, D4, 8],
    soft_triplet_note[56, Fs4, 2],
    soft_triplet_note[61, A4, 2],
];

// Coda Lead.
const CODA_LEAD: array[NoteEvent, 5] = [
    note[0, G5, 4],
    note[4, D5, 4],
    note[8, B4, 4],
    note[12, D5, 4],
    note[16, G5, 16],
];

// Coda Harmony.
const CODA_HARMONY: array[NoteEvent, 4] = [
    soft_note[0, B4, 8],
    soft_note[8, G4, 8],
    note[16, B4, 16],
    note[16, D5, 16],
];

// One chord per bar for the bass line, from the end of the intro.
const BASS_SCORE: array[Chord, 16] = [
    Chord[beat = 8, root = G2, fifth = D2, walk = B2],
    Chord[beat = 12, root = G2, fifth = D2, walk = B2],
    Chord[beat = 16, root = C3, fifth = G2, walk = E3],
    Chord[beat = 20, root = D3, fifth = A2, walk = Fs3],
    Chord[beat = 24, root = G2, fifth = D2, walk = B2],
    Chord[beat = 28, root = G2, fifth = D2, walk = B2],
    Chord[beat = 32, root = C3, fifth = G2, walk = E3],
    Chord[beat = 36, root = D3, fifth = A2, walk = Fs3],
    Chord[beat = 40, root = E2, fifth = B2, walk = G3],
    Chord[beat = 44, root = A2, fifth = E2, walk = C3],
    Chord[beat = 48, root = C3, fifth = G2, walk = E3],
    Chord[beat = 52, root = D3, fifth = A2, walk = Fs3],
    Chord[beat = 56, root = G2, fifth = D2, walk = B2],
    Chord[beat = 60, root = G2, fifth = D2, walk = B2],
    Chord[beat = 64, root = C3, fifth = G2, walk = E3],
    Chord[beat = 68, root = D3, fifth = A2, walk = Fs3],
];

// All six lanes share one owned, typed sample buffer. AudioBuffer gives
// the renderer musical names instead of exposing storage arithmetic.
store AudioBuffer {
    frames:      i64;
    mut samples: mut slice[f32];

    op sample[self: AudioBuffer, track: i64, frame: i64] return[f64] {
        return self.samples[track * self.frames + frame] as f64;
    }

    op add[self: AudioBuffer, track: i64, frame: i64, value: f64] {
        set self.samples[track * self.frames + frame] += value as f32;
    }

    op put[self: AudioBuffer, track: i64, frame: i64, value: f64] {
        set self.samples[track * self.frames + frame] = value as f32;
    }
}

// Chamberlin state-variable filter, used to warm up the brass waveforms.
store StateVariableFilter {
    mut low:  f64;
    mut band: f64;

    op process[self: StateVariableFilter, input: f64, cutoff: f64, resonance: f64] return[f64] {
        mut frequency = 2.0 * math::sin[PI * cutoff / (SAMPLE_RATE as f64)];
        if[frequency > 0.85] { set frequency = 0.85; };
        set self.low += frequency * self.band;
        expr high = input - self.low - resonance * self.band;
        set self.band += frequency * high;
        return self.low;
    }
}

// Equal temperament: A4 is 440 Hz, and every semitone is a twelfth root of two.
func note_frequency[pitch: i64] return[f64] {
    return 440.0 * math::pow[2.0, ((pitch as f64) - 69.0) / 12.0];
}

// Hyperbolic tangent gives the master bus its gentle analogue-style saturation.
func saturate[sample: f64] return[f64] {
    if[sample >= 0.0] {
        expr tail = math::exp[0.0 - 2.0 * sample];
        return (1.0 - tail) / (1.0 + tail);
    };
    expr tail = math::exp[2.0 * sample];
    return (tail - 1.0) / (tail + 1.0);
}

// Render one note into its instrument lane.
func synthesize_note[audio: AudioBuffer, start_beat: f64, duration_beats: f64, pitch: i64, voice: i64, soft: bool] {
    expr start_seconds    = start_beat * BEAT_SECONDS;
    expr duration_seconds = duration_beats * BEAT_SECONDS;
    mut first_sample      = (start_seconds * (SAMPLE_RATE as f64)) as[truncate, i64];
    mut sample_count      = ((duration_seconds + 0.04) * (SAMPLE_RATE as f64)) as[truncate, i64];
    if[first_sample < 0] { set first_sample = 0; };
    if[first_sample >= audio.frames] { return; };
    if[first_sample + sample_count > audio.frames] { set sample_count = audio.frames - first_sample; };

    expr frequency    = note_frequency[pitch];
    mut velocity: f64 = 1.0;
    if[soft] { set velocity = 0.45; };
    mut phase_a: f64 = 0.0;
    mut phase_b: f64 = 0.0;
    mut phase_c: f64 = 0.0;
    mut filter       = StateVariableFilter[low = 0.0, band = 0.0];

    over[sample = 0 until sample_count] {
        expr time = (sample as f64) / (SAMPLE_RATE as f64);

        // A tiny downward scoop on the attack, followed by gentle vibrato.
        mut scoop: f64 = 0.0;
        if[time < 0.018] { set scoop = 0.0 - 0.15 * math::exp[0.0 - 180.0 * time]; };
        mut vibrato: f64 = 0.0;
        if[time > 0.12] { set vibrato = math::sin[2.0 * PI * 5.8 * time] * 0.0038; };
        expr played_frequency = frequency * (1.0 + scoop + vibrato);
        set phase_a += played_frequency / (SAMPLE_RATE as f64);
        set phase_b += (played_frequency * 1.0032) / (SAMPLE_RATE as f64);
        set phase_c += (played_frequency * 0.9975) / (SAMPLE_RATE as f64);

        // A short brass-like attack, gentle decay, sustain and release.
        expr attack       = 0.007;
        expr decay        = 0.06;
        expr sustain      = 0.78;
        expr release      = 0.035;
        mut envelope: f64 = 0.0;
        if[time < attack] {
            set envelope = time / attack;
        } elif[time < attack + decay] {
            set envelope = 1.0 - (1.0 - sustain) * ((time - attack) / decay);
        } elif[time < duration_seconds] {
            set envelope = sustain;
        } elif[time < duration_seconds + release] {
            set envelope = sustain * (1.0 - (time - duration_seconds) / release);
        };

        mut output: f64 = 0.0;
        if[voice == BRASS] {
            // Two detuned saw waves and a narrow pulse make the lead sound brassy.
            expr saw_a     = 2.0 * (phase_a - math::floor[phase_a + 0.5]);
            expr saw_b     = 2.0 * (phase_b - math::floor[phase_b + 0.5]);
            mut pulse: f64 = 0.0 - 1.0;
            if[math::fract[phase_c] < 0.22] { set pulse = 1.0; };
            expr waveform = 0.42 * saw_a + 0.33 * saw_b + 0.25 * pulse;
            expr cutoff   = 900.0 + 3800.0 * envelope;
            set output    = filter.process[waveform, cutoff, 0.55] * envelope * 1.35;
        } elif[voice == WARM_HARMONY] {
            // The harmony uses two warm, slightly detuned pulse waves.
            mut pulse_a: f64 = 0.0 - 0.85;
            mut pulse_b: f64 = 0.0 - 0.85;
            if[math::fract[phase_a] < 0.38] { set pulse_a = 0.85; };
            if[math::fract[phase_b] < 0.50] { set pulse_b = 0.85; };
            set output = filter.process[0.55 * pulse_a + 0.45 * pulse_b, 2600.0, 0.70] * envelope;
        } else {
            // A plucked triangle/square blend gives the bass its punch.
            expr phase        = math::fract[phase_a];
            mut triangle: f64 = 3.0 - 4.0 * phase;
            mut square: f64   = 0.0 - 1.0;
            if[phase < 0.5] { set triangle = 4.0 * phase - 1.0; set square = 1.0; };
            mut gate: f64 = 0.0;
            if[time < duration_seconds] { set gate = 1.0; };
            expr pluck  = math::exp[0.0 - 5.5 * time] * 0.65 + 0.35 * gate;
            expr cutoff = 1200.0 + 1500.0 * math::exp[0.0 - 18.0 * time];
            set output  = filter.process[0.6 * triangle + 0.4 * square, cutoff, 0.6] * pluck;
        };

        audio.add[voice, first_sample + sample, output * velocity];
    };
}

// A phrase is a sequence of notes; triplets use their own three-note timing grid.
func render_phrase[audio: AudioBuffer, start_beat: f64, score: slice[NoteEvent], voice: i64] {
    over[i = 0 until score.len] {
        expr event   = score[i];
        mut beat     = start_beat + (event.tick as f64) * 0.25;
        mut duration = (event.length as f64) * 0.25;

        if[event.grace] {
            set beat -= 0.125;
            set duration = 0.125;
        } elif[event.triplet] {
            expr position = event.tick % 8;
            if[position == 0] {
                set beat     = start_beat + ((event.tick / 8) as f64) * 2.0;
                set duration = 0.6875;
            } elif[position == 3] {
                set beat     = start_beat + ((event.tick / 8) as f64) * 2.0 + 0.6875;
                set duration = 0.625;
            } elif[position == 5] {
                set beat     = start_beat + ((event.tick / 8) as f64) * 2.0 + 1.3125;
                set duration = 0.6875;
            };
        };

        synthesize_note[audio, beat, duration, event.pitch, voice, event.soft];
    };
}

// The bass follows the chord list and frames the intro and coda.
func bass_note[audio: AudioBuffer, beat: f64, duration: f64, pitch: i64] {
    synthesize_note[audio, beat, duration, pitch, PLUCKED_BASS, false];
}

func render_bass[audio: AudioBuffer] {
    // Intro.
    bass_note[audio, 0.0, 1.0, G2];
    bass_note[audio, 2.0, 1.0, D2];
    bass_note[audio, 4.0, 1.0, A2];
    bass_note[audio, 6.0, 0.5, D3];
    bass_note[audio, 7.0, 0.5, D3];

    // March: root, fifth, root, walk, fifth in every bar.
    over[i = 0 until BASS_SCORE.len] {
        expr chord = BASS_SCORE[i];
        expr beat  = chord.beat as f64;
        bass_note[audio, beat, 0.50, chord.root];
        bass_note[audio, beat + 1.0, 0.50, chord.fifth];
        bass_note[audio, beat + 2.0, 0.50, chord.root];
        bass_note[audio, beat + 3.0, 0.50, chord.walk];
        bass_note[audio, beat + 3.5, 0.50, chord.fifth];
    };

    // Coda.
    bass_note[audio, 72.0, 1.0, G2];
    bass_note[audio, 74.0, 1.0, D2];
    bass_note[audio, 76.0, 3.0, G2];
}

// A small 15-bit noise generator, advanced once every four samples.
func percussion_noise[seed: i64] return[f64] {
    mut noise: f64 = 0.0 - 1.0;
    if[(seed & 1) != 0] { set noise = 1.0; };
    return noise;
}

func trigger_percussion[audio: AudioBuffer, beat: f64, kind: i64] {
    expr first_sample = (beat * BEAT_SECONDS * (SAMPLE_RATE as f64)) as[truncate, i64];
    expr full_length  = (0.45 * (SAMPLE_RATE as f64)) as i64;
    if[first_sample >= audio.frames] { return; };
    mut length = full_length;
    if[first_sample + length > audio.frames] { set length = audio.frames - first_sample; };
    mut noise_state: i64 = 0x7FFF;

    over[i = 0 until length] {
        expr time = (i as f64) / (SAMPLE_RATE as f64);
        if[i % 4 == 0] {
            expr feedback   = ((noise_state >> 0) ^^ (noise_state >> 1)) & 1;
            set noise_state = (noise_state >> 1) | (feedback << 14);
        };
        expr noise      = percussion_noise[noise_state];
        mut sample: f64 = 0.0;

        if[kind == KICK] {
            expr pitch = 130.0 * math::exp[0.0 - 22.0 * time] + 45.0;
            set sample = math::sin[2.0 * PI * pitch * time] * math::exp[0.0 - 14.0 * time] * 0.8;
        } elif[kind == SNARE] {
            expr body  = math::sin[2.0 * PI * 185.0 * time] * math::exp[0.0 - 28.0 * time];
            expr snap  = noise * math::exp[0.0 - 22.0 * time];
            set sample = (0.4 * body + 0.6 * snap) * 0.55;
        } else {
            set sample = noise * math::exp[0.0 - 4.5 * time] * 0.35;
        };

        audio.add[DRUMS, first_sample + i, sample];
    };
}

// March groove, intro roll and closing hits.
func render_drums[audio: AudioBuffer] {
    trigger_percussion[audio, 0.0, SNARE];
    trigger_percussion[audio, 4.0, CRASH];
    expr roll_beats: array[f64, 4] = [6.0, 6.5, 7.0, 7.5];
    over[i = 0 until 4] { trigger_percussion[audio, roll_beats[i], SNARE]; };

    over[beat = 8 to 70 step 2] {
        if[(beat - 8) % 16 == 0] { trigger_percussion[audio, beat as f64, CRASH]; };
        trigger_percussion[audio, beat as f64, KICK];
        trigger_percussion[audio, (beat as f64) + 1.0, SNARE];
        trigger_percussion[audio, (beat as f64) + 1.5, KICK];
        trigger_percussion[audio, (beat as f64) + 1.75, SNARE];
    };

    trigger_percussion[audio, 72.0, CRASH];
    over[beat = 72 to 75] { trigger_percussion[audio, beat as f64, KICK]; };
    trigger_percussion[audio, 76.0, CRASH];
    trigger_percussion[audio, 76.0, KICK];
}

// Put the phrases together in score order.
func render_score[audio: AudioBuffer] {
    // Intro: beats 0–8.
    render_phrase[audio, 0.0, INTRO_LEAD[:], LEAD];
    render_phrase[audio, 0.0, INTRO_HARMONY[:], HARMONY];

    // A A B A: four 16-beat phrases, beats 8–72.
    render_phrase[audio, 8.0, THEME_A_LEAD[:], LEAD];
    render_phrase[audio, 8.0, THEME_A_HARMONY[:], HARMONY];
    render_phrase[audio, 24.0, THEME_A_LEAD[:], LEAD];
    render_phrase[audio, 24.0, THEME_A_HARMONY[:], HARMONY];
    render_phrase[audio, 40.0, THEME_B_LEAD[:], LEAD];
    render_phrase[audio, 40.0, THEME_B_HARMONY[:], HARMONY];
    render_phrase[audio, 56.0, THEME_A_LEAD[:], LEAD];
    render_phrase[audio, 56.0, THEME_A_HARMONY[:], HARMONY];

    // Coda: beats 72–80.
    render_phrase[audio, 72.0, CODA_LEAD[:], LEAD];
    render_phrase[audio, 72.0, CODA_HARMONY[:], HARMONY];

    render_bass[audio];
    render_drums[audio];
}

// Cross-delay and stereo master bus.
func render_stereo[audio: AudioBuffer, pcm: mut slice[u8]] {
    expr left_delay  = (0.038 * (SAMPLE_RATE as f64)) as i64;
    expr right_delay = (0.053 * (SAMPLE_RATE as f64)) as i64;

    over[frame = 0 until audio.frames] {
        expr lead      = audio.sample[LEAD, frame];
        expr harmony   = audio.sample[HARMONY, frame];
        expr bass      = audio.sample[BASS, frame];
        expr drums     = audio.sample[DRUMS, frame];
        expr dry_left  = lead * 0.50 + harmony * 0.22 + bass * 0.30 + drums * 0.25;
        expr dry_right = lead * 0.38 + harmony * 0.35 + bass * 0.30 + drums * 0.25;

        mut echo_left: f64  = 0.0;
        mut echo_right: f64 = 0.0;
        if[frame >= left_delay] {
            set echo_left = audio.sample[RIGHT_ECHO, frame - left_delay] * 0.24;
        };
        if[frame >= right_delay] {
            set echo_right = audio.sample[LEFT_ECHO, frame - right_delay] * 0.24;
        };

        audio.put[LEFT_ECHO, frame, dry_left + echo_left];
        audio.put[RIGHT_ECHO, frame, dry_right + echo_right];

        expr left  = saturate[(dry_left + echo_left) * 1.15];
        expr right = saturate[(dry_right + echo_right) * 1.15];
        encode_sample[pcm, frame * 4, left];
        encode_sample[pcm, frame * 4 + 2, right];
    };
}

// Convert one floating-point sample to little-endian signed 16-bit PCM.
func encode_sample[pcm: mut slice[u8], offset: i64, sample: f64] {
    expr amplitude = (sample * 29500.0) as[truncate, i64];
    mut bits       = amplitude;
    if[bits < 0] { set bits += 65536; };
    set pcm[offset]     = (bits & 255) as u8;
    set pcm[offset + 1] = ((bits >> 8) & 255) as u8;
}

// WAV integers are little-endian. These helpers write into bounded slices.
func write_u32_le[bytes: mut slice[u8], offset: i64, value: i64] {
    set bytes[offset]     = (value & 255) as u8;
    set bytes[offset + 1] = ((value >> 8) & 255) as u8;
    set bytes[offset + 2] = ((value >> 16) & 255) as u8;
    set bytes[offset + 3] = ((value >> 24) & 255) as u8;
}

// Write a byte slice completely, even when the operating system writes only
// part of it in one call.
func write_all_bytes[fd: i64, data: slice[u8]] return[i64!error::IOError] {
    mut written: i64 = 0;
    limit[written < (data.len as i64)] {
        match file::write[fd, data[written until (data.len as i64)]] {
            Ok[n] => {
                if[n == 0] { return Err[error::IOError.Other]; };
                set written += n;
            },
            Err[e] => { return Err[e]; },
        };
    };
    return Ok[written];
}

// Assemble a conventional RIFF/WAVE header and write both byte slices.
func write_wav[pcm: slice[u8], frames: i64] return[i64!error::IOError] {
    mut header: array[u8, 44] = [
        82,
        73,
        70,
        70,
        0,
        0,
        0,
        0,
        87,
        65,
        86,
        69,
        102,
        109,
        116,
        32,
        16,
        0,
        0,
        0,
        1,
        0,
        2,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        4,
        0,
        16,
        0,
        100,
        97,
        116,
        97,
        0,
        0,
        0,
        0,
    ];
    write_u32_le[header[:], 4, 36 + frames * 4];
    write_u32_le[header[:], 24, SAMPLE_RATE];
    write_u32_le[header[:], 28, SAMPLE_RATE * 4];
    write_u32_le[header[:], 40, frames * 4];

    expr fd = file::create["tracker_synth.wav"]?;
    match write_all_bytes[fd, header[:]] {
        Ok[n] => {},
        Err[e] => { file::close[fd]; return Err[e]; },
    };
    match write_all_bytes[fd, pcm] {
        Ok[n] => {},
        Err[e] => { file::close[fd]; return Err[e]; },
    };
    file::close[fd];
    return Ok[frames];
}

func main[] return[i64] {
    expr total_beats = 82.0;
    expr frames      = ((total_beats * BEAT_SECONDS * (SAMPLE_RATE as f64)) as[truncate, i64]) + SAMPLE_RATE;
    expr allocator   = heap::default_allocator[];

    // Allocate the six floating-point lanes as one owned, typed slice.
    match alloc_slice[f32][allocator, frames * TRACK_COUNT] {
        Ok[storage] => {
            mut samples: mut slice[f32] = storage[:];
            fill[f32][samples, 0.0];
            mut audio = AudioBuffer[frames = frames, samples = samples];
            render_score[audio];

            // Interleaved left/right PCM, also held in a typed owned slice.
            match alloc_slice[u8][allocator, frames * 4] {
                Ok[output] => {
                    mut pcm: mut slice[u8] = output[:];
                    fill[u8][pcm, 0];
                    render_stereo[audio, pcm];
                    match write_wav[pcm, frames] {
                        Ok[n] => {
                            expr seconds = (n as f64) / (SAMPLE_RATE as f64);
                            io::print["Rendered tracker_synth.wav (", seconds, " sec)\n"];
                        },
                        Err[e] => {
                            io::eprint[["tracker synth: could not write WAV\n"]];
                            free_slice[u8][allocator, output];
                            free_slice[f32][allocator, storage];
                            return 1;
                        },
                    };
                    free_slice[u8][allocator, output];
                },
                Err[e] => {
                    io::eprint[["tracker synth: not enough memory for the WAV output\n"]];
                    free_slice[f32][allocator, storage];
                    return 1;
                },
            };
            free_slice[f32][allocator, storage];
        },
        Err[e] => {
            io::eprint[["tracker synth: not enough memory for the audio tracks\n"]];
            return 1;
        },
    };
    return 0;
}
