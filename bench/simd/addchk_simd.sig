// y = x + y on 1024 i32 with Sigma's overflow check (R010), as simd[i32, 8]
use[std::io];
use[std::time];
func main[] {
    mut xa: array[i32, 1024];
    mut ya: array[i32, 1024];
    limit[i = 0][i < 1024][i += 1] {
        set xa[i] = (i % 3) as i32;
        set ya[i] = 0;
    };
    expr t0 = time::nanos[];
    limit[r = 0][r < 200000][r += 1] {
        limit[i = 0][i < 1024][i += 8] {
            store[ya, i, load[simd[i32, 8], xa, i] + load[simd[i32, 8], ya, i]];
        };
    };
    expr ns      = time::nanos[] - t0;
    expr out     = ya;
    mut sum: i64 = 0;
    limit[i = 0][i < 1024][i += 1] { set sum = sum + out[i] as i64; };
    io::print["sum ", sum, " ns ", ns, "\n"];
}
