// sum_unordered[xs] (book 2.2.3a): the sum of an f32 / f64 array or slice
// in whatever order is fastest (partial sums in SIMD lanes, folded
// pairwise, then the rest in order). Exact here: the values are small
// multiples of 0.5. Lengths below, at and above one vector, and empty.
// expect-out: f32 1538.0
// expect-out: f64 78.0 78.0 3.0 6.0 0.0
// expect-out: big 499500.0
use[std::io];

func total[xs: slice[f64]] return[f64] {
    return sum_unordered[xs];
}

func main[] {
    mut a: array[f32, 1027];
    limit[i = 0][i < 1027][i += 1] { set a[i] = (i % 7) as f32 * 0.5; };
    mut b: array[f64, 13];
    limit[i = 0][i < 13][i += 1] { set b[i] = i as f64; };
    io::print["f32 ", sum_unordered[a], "\n"];
    io::print["f64 ", sum_unordered[b], " ", total[b[..]], " ", total[b[..2]], " ", total[b[..3]], " ", total[b[0..0]], "\n"];
    mut c: array[f64, 1000];
    limit[i = 0][i < 1000][i += 1] { set c[i] = i as f64; };
    io::print["big ", total[c[..]], "\n"];
}
