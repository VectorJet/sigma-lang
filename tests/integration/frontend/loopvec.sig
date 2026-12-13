// sigil's loop vectorizer (-O2): results must match the scalar loop for
// trip counts that are not a multiple of the vector width, a nonzero start,
// 4- and 8-byte lanes, integer bitwise lanes, and slices that overlap (the
// runtime check sends those to the scalar loop).
// expect-out: f32 1027 1411.5
// expect-out: f64 from 3 23.0
// expect-out: xor 13688
// expect-out: shifted 1.0 2.0 4.0 8.0 16.0 32.0
// expect-out: disjoint 0.0 2.0 4.0 6.0 8.0 10.0
// expect-out: branch ints -1216791903061992357 1456183499034938767
// expect-out: branch floats 170476.0
use[std::io];

func scale_into[dst: mut slice[f64], src: slice[f64], n: i64] {
    limit[i = 0][i < n][i += 1] {
        set dst[i] = src[i] * 2.0;
    };
}

func main[] {
    mut xa: array[f32, 1027];
    mut ya: array[f32, 1027];
    limit[i = 0][i < 1027][i += 1] {
        set xa[i] = (i % 7) as f32 * 0.5;
        set ya[i] = 1.0;
    };
    limit[i = 0][i < 1027][i += 1] {
        set ya[i] = xa[i] * 0.25 + ya[i];
    };
    mut s: f64 = 0.0;
    limit[i = 0][i < 1027][i += 1] { set s = s + ya[i] as f64; };
    io::print["f32 1027 ", s, "\n"];

    mut da: array[f64, 13];
    limit[i = 0][i < 13][i += 1] { set da[i] = 1.0; };
    limit[i = 3][i < 13][i += 1] {
        set da[i] = da[i] + 1.0;
    };
    mut t: f64 = 0.0;
    limit[i = 0][i < 13][i += 1] { set t = t + da[i]; };
    io::print["f64 from 3 ", t, "\n"];

    mut wa: array[i32, 101];
    mut wb: array[i32, 101];
    limit[i = 0][i < 101][i += 1] {
        set wa[i] = i as i32;
        set wb[i] = (i * 3) as i32;
    };
    limit[i = 0][i < 101][i += 1] {
        set wb[i] = wb[i] ^^ wa[i];
    };
    mut w: i64 = 0;
    limit[i = 0][i < 101][i += 1] { set w = w + wb[i] as i64; };
    io::print["xor ", w, "\n"];

    // dst is src one element on: each element doubles the one the
    // previous iteration wrote
    mut ov: array[f64, 7];
    limit[i = 0][i < 7][i += 1] { set ov[i] = 1.0; };
    scale_into[ov[1..], ov[..6], 5];
    io::print["shifted ", ov[0], " ", ov[1], " ", ov[2], " ", ov[3], " ", ov[4], " ", ov[5], "\n"];

    mut pa: array[f64, 6];
    mut pb: array[f64, 6];
    limit[i = 0][i < 6][i += 1] { set pa[i] = i as f64; };
    scale_into[pb[..], pa[..], 6];
    io::print["disjoint ", pb[0], " ", pb[1], " ", pb[2], " ", pb[3], " ", pb[4], " ", pb[5], "\n"];
    branches[];
}

// if/else in the body: compares become lane masks, both arms run, the
// stores to the same element merge into one store of a select
func branches[] {
    mut xs: array[i32, 37];
    mut ys: array[i32, 37];
    limit[i = 0][i < 37][i += 1] { set xs[i] = ((i * 37) % 23) as i32; };
    // >= and != have no direct lane compare: the arms swap
    limit[i = 0][i < 37][i += 1] {
        expr x = xs[i];
        if[x >= 11] { set ys[i] = x -% 11; } else { set ys[i] = x +% 100; };
    };
    mut a: i64 = 0;
    limit[i = 0][i < 37][i += 1] { set a = a *% 3 +% ys[i] as i64; };
    limit[i = 0][i < 37][i += 1] {
        expr x = xs[i];
        if[x != 7] { set ys[i] = x ^^ 5; } else { set ys[i] = 0; };
    };
    mut b: i64 = 0;
    limit[i = 0][i < 37][i += 1] { set b = b *% 3 +% ys[i] as i64; };
    io::print["branch ints ", a, " ", b, "\n"];

    // floats, with NaN lanes: x < 1.0 and x >= 1.0 are both false on NaN
    mut fs: array[f64, 11];
    mut gs: array[f64, 11];
    expr nan = 0.0 / 0.0;
    limit[i = 0][i < 11][i += 1] { set fs[i] = (i % 4) as f64 * 0.5; };
    set fs[3] = nan;
    set fs[8] = nan;
    limit[i = 0][i < 11][i += 1] {
        expr x = fs[i];
        if[x >= 1.0] { set gs[i] = 1.0; } else { set gs[i] = 2.0; };
    };
    mut c: f64 = 0.0;
    limit[i = 0][i < 11][i += 1] { set c = c * 3.0 + gs[i]; };
    io::print["branch floats ", c, "\n"];
}
