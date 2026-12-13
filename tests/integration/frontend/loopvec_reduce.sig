// sigil's loop vectorizer: wrapping integer reductions (+%, ^^, &, |) run
// lane-wise and fold at the end (exact in any order). A checked `+` sum is
// not vectorized: [MAX, 1, -1] overflows on the second element in order but
// in no lane, so only the scalar loop panics where it should (R010).
// expect-out: wrap 506700746 xor 338799 and 0 or 1048575
// expect-out: small 16
// expect-exit: 10
use[std::io];

func checked_sum[xs: slice[i32], n: i64] return[i32] {
    mut s: i32 = 0;
    limit[i = 0][i < n][i += 1] { set s = s + xs[i]; };
    return s;
}

func main[] {
    mut xs: array[i32, 1031];
    limit[i = 0][i < 1031][i += 1] { set xs[i] = ((i * 7919) % 1000003) as i32; };
    mut s: i32 = 5;
    mut x: i32 = 0;
    mut a: i32 = 0 - 1;
    mut o: i32 = 0;
    limit[i = 0][i < 1031][i += 1] { set s = s +% xs[i]; };
    limit[i = 0][i < 1031][i += 1] { set x = x ^^ xs[i]; };
    limit[i = 0][i < 1031][i += 1] { set a = a & xs[i]; };
    limit[i = 0][i < 1031][i += 1] { set o = o | xs[i]; };
    io::print["wrap ", s, " xor ", x, " and ", a, " or ", o, "\n"];

    mut ys: array[i32, 9];
    limit[i = 0][i < 9][i += 1] { set ys[i] = (i % 5) as i32; };
    io::print["small ", checked_sum[ys[..], 9], "\n"];
    set ys[4] = 2147483647;
    set ys[5] = 1;
    set ys[6] = 0 - 1;
    limit[i = 0][i < 4][i += 1] { set ys[i] = 0; };
    io::print["", checked_sum[ys[..], 7], "\n"];
}
