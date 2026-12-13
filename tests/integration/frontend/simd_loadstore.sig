// load / store of simd[T, N] at an element offset of an array or slice
// (book 2.2.3a): an unaligned offset, a slice, a dynamic index.
// expect-out: 3.0 4.0 5.0 6.0 | 16 | 0 1 20 30 40 50 6 7
// expect-out: 154 | 5 5 5 5 9
use[std::io];
func sum8[xs: slice[i32]] return[i32] {
    mut acc = load[simd[i32, 4], xs, 0];
    mut i: u64 = 4;
    limit[i + 4 <= len[xs]][i += 4] {
        set acc = acc + load[simd[i32, 4], xs, i];
    };
    return acc[0] + acc[1] + acc[2] + acc[3];
}
func fill[ys: mut slice[u8], at: i64, v: u8] {
    store[ys, at, (([0, 0, 0, 0] as array[u8, 4]) as simd[u8, 4]) + v];
}
func main[] {
    expr fa: array[f32, 8] = [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0];
    expr v = load[simd[f32, 4], fa, 2];
    io::print[v[0], " ", v[1], " ", v[2], " ", v[3], " | "];
    expr ia: array[i32, 8] = [1, 1, 2, 2, 3, 3, 2, 2];
    io::print[sum8[ia], " | "];
    mut ib: array[i32, 8] = [0, 1, 2, 3, 4, 5, 6, 7];
    expr k: i64 = 2;
    store[ib, k, load[simd[i32, 4], ib, k] * 10];
    expr hi = load[simd[i32, 4], ib, 4];
    io::print[
        ib[0], " ", ib[1], " ", ib[2], " ", ib[3], " ",
        hi[0], " ", hi[1], " ", hi[2], " ", hi[3], "\n", sum8[ib], " | "
    ];
    mut bytes: array[u8, 5] = [9, 9, 9, 9, 9];
    fill[bytes, 0, 5];
    io::print[bytes[0], " ", bytes[1], " ", bytes[2], " ", bytes[3], " ", bytes[4], "\n"];
}
