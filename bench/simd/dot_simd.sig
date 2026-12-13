// dot product of 1024 f32, 200000 times: lane-wise partial sums in a
// simd[f32, 8] accumulator, added across lanes at the end
use[std::io];
use[std::time];
func main[] {
    mut xa: array[f32, 1024];
    mut ya: array[f32, 1024];
    limit[i = 0][i < 1024][i += 1] {
        set xa[i] = (i % 7) as f32 * 0.5;
        set ya[i] = (i % 3) as f32;
    };
    mut total: f64 = 0.0;
    expr t0        = time::nanos[];
    limit[r = 0][r < 200000][r += 1] {
        mut acc: simd[f32, 8] = load[simd[f32, 8], xa, 0] * 0.0;
        limit[i = 0][i < 1024][i += 8] {
            set acc = acc + load[simd[f32, 8], xa, i] * load[simd[f32, 8], ya, i];
        };
        set total = total + (acc[0] + acc[1] + acc[2] + acc[3] + acc[4] + acc[5] + acc[6] + acc[7]) as f64;
    };
    expr ns = time::nanos[] - t0;
    io::print["sum ", total, " ns ", ns, "\n"];
}
