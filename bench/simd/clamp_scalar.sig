// clamp, element by element (the same work as clamp_simd.sig)
use[std::io];
use[std::time];
func main[] {
    mut xa: array[i32, 1024];
    limit[i = 0][i < 1024][i += 1] {
        set xa[i] = ((i * 37) % 1000) as i32;
    };
    expr t0 = time::nanos[];
    limit[r = 0][r < 200000][r += 1] {
        limit[i = 0][i < 1024][i += 1] {
            expr x = xa[i];
            if[x > 500] { set xa[i] = x -% 499; } else { set xa[i] = x +% 500; };
        };
    };
    expr ns      = time::nanos[] - t0;
    mut sum: i64 = 0;
    limit[i = 0][i < 1024][i += 1] { set sum = sum + xa[i] as i64; };
    io::print["sum ", sum, " ns ", ns, "\n"];
}
