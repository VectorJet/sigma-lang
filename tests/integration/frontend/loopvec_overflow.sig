// sigil's loop vectorizer keeps Sigma's checked `+`: the vector loop
// computes the overflow test lane-wise and, when any lane would overflow,
// leaves to the scalar loop before storing anything, so the panic (R010)
// comes from the same element and line as without vectorization.
// expect-out: sum 3078
// expect-out: stored 3 3 3 3 3 2147483647
// expect-exit: 10
use[std::io];

func add_into[ys: mut slice[i32], xs: slice[i32], n: i64] {
    limit[i = 0][i < n][i += 1] {
        set ys[i] = xs[i] + ys[i];
    };
}

func main[] {
    mut xs: array[i32, 1027];
    mut ys: array[i32, 1027];
    limit[i = 0][i < 1027][i += 1] {
        set xs[i] = (i % 5) as i32;
        set ys[i] = 1;
    };
    add_into[ys[..], xs[..], 1027];
    mut s: i64 = 0;
    limit[i = 0][i < 1027][i += 1] { set s = s + ys[i] as i64; };
    io::print["sum ", s, "\n"];

    // lane 5 of the first vector overflows: elements 0..4 are stored by
    // the scalar loop before it panics there
    mut a: array[i32, 9];
    mut b: array[i32, 9];
    limit[i = 0][i < 9][i += 1] {
        set a[i] = 2;
        set b[i] = 1;
    };
    set b[5] = 2147483647;
    add_into[b[..], a[..], 5];
    io::print["stored ", b[0], " ", b[1], " ", b[2], " ", b[3], " ", b[4], " ", b[5], "\n"];
    add_into[b[..], a[..], 9];
    io::print["unreachable\n"];
}
