// simd[f32, 16] load / store: four 16-byte chunks, which arm64 pairs into
// ldp / stp at [x] and [x, #32] (book 2.2.3a).
// expect-out: 4096.0
use[std::io];
func main[] {
    mut xa: array[f32, 64];
    limit[i = 0][i < 64][i += 1] { set xa[i] = i as f32; };
    limit[i = 0][i < 64][i += 16] {
        store[xa, i, load[simd[f32, 16], xa, i] * 2.0 + 1.0];
    };
    mut s: f32 = 0.0;
    limit[i = 0][i < 64][i += 1] { set s = s + xa[i]; };
    io::print[s, "\n"];
}
