// every sound channel at once: tones on channels 1 and 2, a custom waveform on
// channel 3, noise on channel 4 and streamed PCM on direct sound A.
use[gba];
use[gba::sound];

func main[] {
    sound::on[];
    sound::tone[440, 0];
    sound::tone2[660, 0];
    // a triangle-ish 32-sample wave: 16 bytes, two 4-bit samples each
    expr w: u32 = gba::EWRAM + 256;
    limit[i = 0][i < 4][i += 1] {
        gba::write32[w + (i as u32) * 4, 4022250974 - (i as u32) * 286331153 / 2];
    };
    sound::wave_load[w];
    sound::wave_play[220];
    sound::noise[4, 1, false, 0];
    // PCM: a 400 Hz square wave at 16384 samples per second
    expr pcm: u32 = gba::EWRAM + 1024;
    sound::pcm_square[pcm, 4096, 41];
    sound::pcm_play[pcm, 16384];
    gba::wait_vblank[];
    gba::wait_vblank[];
    gba::write16[gba::EWRAM, sound::playing[]];
    gba::write32[gba::EWRAM + 4, gba::read32[pcm]];
}
