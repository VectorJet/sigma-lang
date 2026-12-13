// sigil's loop vectorizer hoists a slice loop's bounds checks into its guard
// (n <=u len). A trip count past the slice must still panic (R001), from
// the scalar loop, exactly as without vectorization; one that fits runs.
// expect-out: fits 2.0 4.0 6.0 8.0 10.0 12.0
// expect-exit: 1
use[std::io];

func scale_into[dst: mut slice[f64], src: slice[f64], n: i64] {
    limit[i = 0][i < n][i += 1] {
        set dst[i] = src[i] * 2.0;
    };
}

func main[] {
    mut a: array[f64, 6];
    mut b: array[f64, 6];
    limit[i = 0][i < 6][i += 1] { set a[i] = (i + 1) as f64; };
    scale_into[b[..], a[..], 6];
    io::print["fits ", b[0], " ", b[1], " ", b[2], " ", b[3], " ", b[4], " ", b[5], "\n"];
    scale_into[b[..], a[..], 9];
    io::print["unreachable\n"];
}
