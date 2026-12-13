// y = a * x + y on 1024 f32, 200000 times, loaded and stored as simd[f32, 8].
use[std::io];
use[std::time];
func main[] {
    mut xa: array[f32, 1024];
    mut ya: array[f32, 1024];
    limit[i = 0][i < 1024][i += 1] {
        set xa[i] = (i % 17) as f32 * 0.25;
        set ya[i] = (i % 5) as f32;
    };
    expr t0 = time::nanos[];
    limit[r = 0][r < 200000][r += 1] {
        limit[i = 0][i < 1024][i += 8] {
            store[ya, i, load[simd[f32, 8], xa, i] * 0.5 + load[simd[f32, 8], ya, i]];
        };
    };
    expr ns      = time::nanos[] - t0;
    expr out     = ya;
    mut sum: f64 = 0.0;
    limit[i = 0][i < 1024][i += 1] { set sum = sum + out[i] as f64; };
    io::print["sum ", sum, " ns ", ns, "\n"];
}
