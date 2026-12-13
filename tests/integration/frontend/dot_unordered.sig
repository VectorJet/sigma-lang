// dot_unordered[xs, ys] (book 2.2.3a): sum of xs[i] * ys[i] over two f32 /
// f64 arrays or slices of one length, added in any order. Exact here (small
// integers). Slices of different lengths panic (R001).
// expect-out: f32 1027 1537.0
// expect-out: f64 650.0 14.0 0.0
// expect-exit: 1
use[std::io];

func dot[xs: slice[f64], ys: slice[f64]] return[f64] {
    return dot_unordered[xs, ys];
}

func main[] {
    mut a: array[f32, 1027];
    mut b: array[f32, 1027];
    limit[i = 0][i < 1027][i += 1] {
        set a[i] = (i % 3) as f32;
        set b[i] = (i % 4) as f32;
    };
    io::print["f32 1027 ", dot_unordered[a, b], "\n"];
    mut c: array[f64, 13];
    limit[i = 0][i < 13][i += 1] { set c[i] = i as f64; };
    io::print["f64 ", dot_unordered[c, c], " ", dot[c[..3], c[..3]], " ", dot[c[0..0], c[0..0]], "\n"];
    io::print["", dot[c[..3], c[..4]], "\n"];
}
