// select in a loop that feeds its own result back (acc = select[m, x, acc])
// and a nested select: arm64 fuses each into one bsl / bit / bif
// (book 2.2.3a).
// expect-out: 9 9 9 9 9 9 9 9 | 0 1 2 3 4 5 6 7
use[std::io];
func main[] {
    expr xa: array[i32, 16] = [3, 9, 1, 2, 7, 0, 4, 6, 5, 2, 9, 8, 1, 7, 3, 2];
    mut hi = load[simd[i32, 8], xa, 0] * 0;
    mut lo = hi + 100;
    mut i: u64 = 0;
    limit[i + 8 <= 16][i += 1] {
        expr x = load[simd[i32, 8], xa, i];
        set hi = select[x > hi, x, hi];
        set lo = select[x >= lo, lo, x];
    };
    expr ix: array[i32, 8] = [0, 1, 2, 3, 4, 5, 6, 7];
    expr k = ix as simd[i32, 8];
    expr pick = select[k < 4, k, select[k >= 4, k, k + 1]];
    io::print[
        hi[0], " ", hi[1], " ", hi[2], " ", hi[3], " ", hi[4], " ", hi[5], " ", hi[6], " ", hi[7], " | ",
        pick[0], " ", pick[1], " ", pick[2], " ", pick[3], " ", pick[4], " ", pick[5], " ", pick[6], " ", pick[7], "\n"
    ];
}
