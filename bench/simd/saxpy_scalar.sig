// saxpy, element by element (the same work as saxpy_simd.sig)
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
        limit[i = 0][i < 1024][i += 1] {
            set ya[i] = xa[i] * 0.5 + ya[i];
        };
    };
    expr ns      = time::nanos[] - t0;
    mut sum: f64 = 0.0;
    limit[i = 0][i < 1024][i += 1] { set sum = sum + ya[i] as f64; };
    io::print["sum ", sum, " ns ", ns, "\n"];
}
