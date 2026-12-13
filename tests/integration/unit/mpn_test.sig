// compiler/core/mpn (the bc engine's limb layer): fixed vectors for each
// Knuth D correction path (qhat = B - 1, refinement, add-back), then a
// self-checking fuzz over an edge-value limb alphabet (q * d + r == n,
// r < d, shifts invert, decimal text round-trips).
// flags: --test
// args: -q
// expect-out: test result: ok. 8 passed; 0 failed; 0 filtered out
use[std::alloc::heap];
use[sigma::compiler::core::mpn];

// per case: nn, dn, n[nn], d[dn], q[nn - dn + 1], r[dn] (from Python ints)
expr DIV_VEC: array[u64, 191] = [5, 3, 2, 0, 0, 1, 6148914691236517205, 2, 6148914691236517205, 6148914691236517205, 3, 18446744073709551615, 0, 18446744073709551612, 2, 6148914691236517203, 5, 3, 9223372036854775808, 9223372036854775807, 9223372036854775808, 6148914691236517205, 9223372036854775807, 18446744073709551614, 9223372036854775807, 9223372036854775807, 12297829382473034410, 18446744073709551615, 0, 15372286728091293012, 9223372036854775806, 6148914691236517207, 4, 3, 6148914691236517205, 1, 9223372036854775809, 12297829382473034410, 18446744073709551614, 0, 1, 15372286728091293016, 12297829382473034409, 5, 9223372036854775805, 0, 3, 2, 18446744073709551614, 9223372036854775809, 18446744073709551615, 18446744073709551615, 6148914691236517205, 18446744073709551608, 2, 18446744073709551606, 3074457345618258612, 6, 4, 0, 2, 0, 18446744073709551615, 18446744073709551615, 18446744073709551614, 9223372036854775807, 18446744073709551615, 18446744073709551615, 18446744073709551614, 18446744073709551615, 18446744073709551615, 0, 9223372036854775807, 1, 9223372036854775809, 18446744073709551614, 6, 3, 18446744073709551614, 1, 1, 9223372036854775808, 9223372036854775809, 12297829382473034410, 18446744073709551615, 1, 12297829382473034410, 18446744073709551615, 13835058055282163711, 0, 1, 18446744073709551613, 13835058055282163715, 3074457345618258603, 6, 4, 0, 2, 0, 18446744073709551615, 18446744073709551615, 18446744073709551614, 9223372036854775807, 18446744073709551615, 18446744073709551615, 18446744073709551614, 18446744073709551615, 18446744073709551615, 0, 9223372036854775807, 1, 9223372036854775809, 18446744073709551614, 5, 3, 12297829382473034410, 6148914691236517205, 0, 0, 18446744073709551615, 18446744073709551614, 2, 18446744073709551615, 18446744073709551612, 18446744073709551615, 0, 12297829382473034402, 6148914691236517217, 18446744073709551614, 5, 3, 12297829382473034410, 6148914691236517205, 0, 0, 18446744073709551615, 18446744073709551614, 2, 18446744073709551615, 18446744073709551612, 18446744073709551615, 0, 12297829382473034402, 6148914691236517217, 18446744073709551614, 4, 3, 18446744073709551615, 6148914691236517205, 12297829382473034410, 12297829382473034410, 18446744073709551615, 9223372036854775807, 6148914691236517205, 18446744073709551614, 1, 18446744073709551613, 6148914691236517207, 6148914691236517205, 5, 3, 2, 0, 0, 1, 6148914691236517205, 2, 6148914691236517205, 6148914691236517205, 3, 18446744073709551615, 0, 18446744073709551612, 2, 6148914691236517203, 5, 3, 9223372036854775808, 9223372036854775807, 9223372036854775808, 6148914691236517205, 9223372036854775807, 18446744073709551614, 9223372036854775807, 9223372036854775807, 12297829382473034410, 18446744073709551615, 0, 15372286728091293012, 9223372036854775806, 6148914691236517207];
expr DIV_CASES: i64 = 12;

expr ALPHA: array[u64, 10] = [
    0, 1, 2, 9223372036854775807, 9223372036854775808, 9223372036854775809,
    18446744073709551614, 18446744073709551615, 6148914691236517205, 12297829382473034410,
];

mut G_seed: u64 = 88172645463325252;

func rnd[] return[u64] {
    set G_seed = G_seed ^^ (G_seed << 13);
    set G_seed = G_seed ^^ (G_seed >> 7);
    set G_seed = G_seed ^^ (G_seed << 17);
    return G_seed;
}

// half the limbs from the edge alphabet, half uniform
func rlimb[] return[u64] {
    if[rnd[] % 4 == 0] {
        return rnd[];
    };
    return ALPHA[(rnd[] % 10) as i64];
}

func mem[n: i64] return[i64] {
    @unsafe {
        match heap::malloc[n * 8 + 8] {
            Ok[p] => { return bitcast[p, i64]; },
            Err[e] => { return 0; },
        };
    };
}

mut G_scr: i64 = 0;

func fill[p: i64, n: i64] {
    over[i = 0 until n] {
        mpn::mp_put[p, i as i64, rlimb[]];
    };
}

func same[a: i64, b: i64, n: i64] return[bool] {
    return mpn::mpn_cmp[a, b, n] == 0;
}

func scr[] {
    if[G_scr == 0] {
        set G_scr = mem[mpn::mpn_mul_itch[800, 800]];
    };
}

func test_div_vectors[] {
    scr[];
    expr n = mem[16]; expr d = mem[16]; expr q = mem[16]; expr r = mem[16]; expr t = mem[40];
    expr eq = mem[16]; expr er = mem[16];
    mut at: i64 = 0;
    over[c = 0 until DIV_CASES] {
        expr nn = DIV_VEC[at] as i64;
        expr dn = DIV_VEC[at + 1] as i64;
        set at = at + 2;
        over[i = 0 until nn] { mpn::mp_put[n, i as i64, DIV_VEC[at + i as i64]]; };
        set at = at + nn;
        over[i = 0 until dn] { mpn::mp_put[d, i as i64, DIV_VEC[at + i as i64]]; };
        set at = at + dn;
        over[i = 0 until nn - dn + 1] { mpn::mp_put[eq, i as i64, DIV_VEC[at + i as i64]]; };
        set at = at + nn - dn + 1;
        over[i = 0 until dn] { mpn::mp_put[er, i as i64, DIV_VEC[at + i as i64]]; };
        set at = at + dn;
        mpn::mpn_div_qr[q, r, n, nn, d, dn, t];
        test::check[same[q, eq, nn - dn + 1], "quotient"];
        test::check[same[r, er, dn], "remainder"];
    };
}

// q * d + r == n and r < d, for random n[nn], d[dn]
func test_div_fuzz[] {
    scr[];
    expr n = mem[16]; expr d = mem[16]; expr q = mem[16]; expr r = mem[16]; expr t = mem[40];
    expr p = mem[34];
    over[it = 0 until 1500] {
        expr dn = (rnd[] % 5 + 1) as i64;
        expr nn = dn + (rnd[] % 6) as i64;
        fill[n, nn];
        fill[d, dn];
        if[mpn::mp_get[d, dn - 1] == 0] {
            mpn::mp_put[d, dn - 1, rlimb[] | 1];
        };
        if[it % 2 == 1] {
            // n = d B^j - 1: every quotient limb is B - 1, so the top
            // halves meet and the estimate takes q = B^h - 1
            expr j = nn - dn;
            mpn::mpn_zero[n, j];
            mpn::mpn_copyi[n + j * 8, d, dn];
            mpn::mpn_sub_1[n, n, nn, 1];
        };
        mpn::mpn_div_qr[q, r, n, nn, d, dn, t];
        test::check[mpn::mpn_cmp[r, d, dn] < 0, "r < d"];
        expr qn = nn - dn + 1;
        if[qn >= dn] {
            mpn::mpn_mul[p, q, qn, d, dn, G_scr];
        } else {
            mpn::mpn_mul[p, d, dn, q, qn, G_scr];
        };
        expr cy = mpn::mpn_add_n[p, p, r, dn];
        test::check[mpn::mpn_add_1[p + dn * 8, p + dn * 8, qn, cy] == 0, "no carry out"];
        test::check[same[p, n, nn], "q * d + r == n"];
        test::check[mpn::mpn_normalized_size[p + nn * 8, qn + dn - nn] == 0, "no high limbs"];
    };
}

// (a * b) / b == a, remainder 0
// Burnikel-Ziegler against Knuth D: divisors past the threshold, odd and
// padded block sizes, edge-value limbs
func test_burnikel_ziegler[] {
    expr n = mem[1400]; expr d = mem[700]; expr q = mem[1400]; expr r = mem[700];
    expr q2 = mem[1400]; expr r2 = mem[700];
    expr t = mem[mpn::mpn_div_qr_itch[1400, 700]];
    over[it = 0 until 40] {
        expr dn = (rnd[] % 600 + 60) as i64;
        expr nn = dn + 60 + (rnd[] % 700) as i64;
        fill[n, nn];
        fill[d, dn];
        if[mpn::mp_get[d, dn - 1] == 0] {
            mpn::mp_put[d, dn - 1, rlimb[] | 1];
        };
        if[it % 2 == 1] {
            // n = d B^j - 1: every quotient limb is B - 1, so the top
            // halves meet and the estimate takes q = B^h - 1
            expr j = nn - dn;
            mpn::mpn_zero[n, j];
            mpn::mpn_copyi[n + j * 8, d, dn];
            mpn::mpn_sub_1[n, n, nn, 1];
        };
        mpn::mpn_div_qr[q, r, n, nn, d, dn, t];
        mpn::mpn_div_qr_knuth[q2, r2, n, nn, d, dn, t];
        test::check[same[q, q2, nn - dn + 1], "BZ quotient"];
        test::check[same[r, r2, dn], "BZ remainder"];
    };
}

// the scratch bounds are tight: canaries just past mpn_div_qr_itch and
// mpn_mul_n_itch limbs survive the largest calls
func canary_ok[p: i64, n: i64] return[bool] {
    mut ok = true;
    over[i = 0 until 8] {
        if[mpn::mp_get[p, n + i as i64] != 6148914691236517205] {
            set ok = false;
        };
    };
    return ok;
}

func set_canary[p: i64, n: i64] {
    over[i = 0 until 8] {
        mpn::mp_put[p, n + i as i64, 6148914691236517205];
    };
}

func test_scratch_bounds[] {
    expr a = mem[1800]; expr b = mem[900]; expr q = mem[1800]; expr r = mem[1800];
    over[it = 0 until 12] {
        expr dn = (rnd[] % 840 + 60) as i64;
        expr nn = dn + 60 + (rnd[] % 840) as i64;
        fill[a, nn];
        fill[b, dn];
        mpn::mp_put[b, dn - 1, rnd[] | 1];
        expr di = mpn::mpn_div_qr_itch[nn, dn];
        expr t = mem[di + 8];
        set_canary[t, di];
        mpn::mpn_div_qr[q, r, a, nn, b, dn, t];
        test::check[canary_ok[t, di], "div scratch bound"];
        expr mi = mpn::mpn_mul_n_itch[dn];
        expr t2 = mem[mi + 8];
        set_canary[t2, mi];
        mpn::mpn_mul_n[r, a, b, dn, t2];
        test::check[canary_ok[t2, mi], "mul_n scratch bound"];
    };
}

// Karatsuba and Toom-3 (balanced, odd sizes, long-by-short chunks)
// against schoolbook
func test_karatsuba[] {
    scr[];
    expr a = mem[800]; expr b = mem[800]; expr p = mem[1600]; expr p2 = mem[1600];
    over[it = 0 until 60] {
        expr an = (rnd[] % 680 + 24) as i64;
        expr bn = (rnd[] % an as u64 + 1) as i64;
        fill[a, an];
        fill[b, bn];
        mpn::mpn_mul[p, a, an, b, bn, G_scr];
        mpn::mpn_mul_basecase[p2, a, an, b, bn];
        test::check[same[p, p2, an + bn], "karatsuba == schoolbook"];
    };
}

func test_mul_fuzz[] {
    scr[];
    expr a = mem[16]; expr b = mem[16]; expr p = mem[34]; expr q = mem[34]; expr r = mem[16]; expr t = mem[60];
    over[it = 0 until 800] {
        expr an = (rnd[] % 8 + 1) as i64;
        expr bn = (rnd[] % an as u64 + 1) as i64;
        fill[a, an];
        fill[b, bn];
        if[mpn::mp_get[b, bn - 1] == 0] {
            mpn::mp_put[b, bn - 1, 1];
        };
        mpn::mpn_mul[p, a, an, b, bn, G_scr];
        mpn::mpn_div_qr[q, r, p, an + bn, b, bn, t];
        test::check[same[q, a, an], "(a * b) / b"];
        test::check[mpn::mp_get[q, an] == 0, "quotient size"];
        test::check[mpn::mpn_normalized_size[r, bn] == 0, "remainder 0"];
    };
}

func test_shift_bits[] {
    expr a = mem[16]; expr r = mem[16];
    over[it = 0 until 500] {
        expr n = (rnd[] % 8 + 1) as i64;
        expr k = (rnd[] % 63 + 1) as i64;
        fill[a, n];
        mpn::mp_put[r, n, mpn::mpn_lshift[r, a, n, k]];
        test::check[mpn::mpn_rshift[r, r, n + 1, k] == 0, "no bits lost"];
        test::check[same[r, a, n], "(a << k) >> k"];
    };
    // a ^^ b == (a | b) - (a & b), limb by limb
    expr b = mem[16]; expr x = mem[16]; expr o = mem[16]; expr n2 = mem[16];
    over[it = 0 until 200] {
        expr n = (rnd[] % 8 + 1) as i64;
        fill[a, n];
        fill[b, n];
        mpn::mpn_xor_n[x, a, b, n];
        mpn::mpn_ior_n[o, a, b, n];
        mpn::mpn_and_n[n2, a, b, n];
        test::check[mpn::mpn_sub_n[o, o, n2, n] == 0, "or >= and"];
        test::check[same[x, o, n], "xor"];
        mpn::mpn_com[x, a, n];
        mpn::mpn_and_n[x, x, a, n];
        test::eq[mpn::mpn_normalized_size[x, n], 0];
    };
    test::check[(rnd[] ^^ 0) != 1, "xorshift uses ^^"];
    test::eq[mpn::mp_clz[0], 64];
    test::eq[mpn::mp_clz[1], 63];
    test::eq[mpn::mp_ctz[9223372036854775808], 63];
    test::eq[mpn::mp_popcount[18446744073709551615], 64];
    test::check[mpn::mp_umul_hi[18446744073709551615, 18446744073709551615] == 18446744073709551614, "umul_hi"];
}

func test_decimal[] {
    expr a = mem[8]; expr b = mem[8]; expr txt = mem[40];
    // 2^256
    mpn::mpn_zero[a, 5];
    mpn::mp_put[a, 4, 1];
    expr len = mpn::mpn_get_str10[txt, a, 5];
    @unsafe {
        test::eq_str[view[bitcast[txt, ptr[u8]], len] as str, "115792089237316195423570985008687907853269984665640564039457584007913129639936"];
    };
    over[it = 0 until 300] {
        expr n = (rnd[] % 6 + 1) as i64;
        fill[a, n];
        mpn::mpn_copyi[b, a, n];
        expr l2 = mpn::mpn_get_str10[txt, b, n];
        mpn::mpn_zero[b, n + 1];
        expr bn = mpn::mpn_set_str10[b, txt, l2];
        expr an = mpn::mpn_normalized_size[a, n];
        test::eq[bn, an];
        test::check[same[a, b, an], "decimal round trip"];
    };
}
