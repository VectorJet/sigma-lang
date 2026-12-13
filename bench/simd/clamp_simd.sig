// z = (x > t) ? x -% t : x +% t on 1024 i32, 200000 times, as simd[i32, 8]
use[std::io];
use[std::time];
func main[] {
    mut xa: array[i32, 1024];
    limit[i = 0][i < 1024][i += 1] {
        set xa[i] = ((i * 37) % 1000) as i32;
    };
    expr t0 = time::nanos[];
    limit[r = 0][r < 200000][r += 1] {
        limit[i = 0][i < 1024][i += 8] {
            expr x = load[simd[i32, 8], xa, i];
            store[xa, i, select[x > 500, x -% 499, x +% 500]];
        };
    };
    expr ns      = time::nanos[] - t0;
    expr out     = xa;
    mut sum: i64 = 0;
    limit[i = 0][i < 1024][i += 1] { set sum = sum + out[i] as i64; };
    io::print["sum ", sum, " ns ", ns, "\n"];
}
