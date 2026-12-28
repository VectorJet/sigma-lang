/*
 * compiler/core/bigint.sig — arbitrary-precision integers for compile-time
 * execution (book 2.2.5.3, 21.1: CTV_Int is exact at any width).
 *
 * A bigint is [sign (0 / 1), used limbs, capacity, limbs...]: u64 limbs,
 * least significant first, magnitude only (sign-magnitude); the arithmetic
 * is the limb layer in mpn.sig. Values are immutable once returned; the
 * arena reclaims nothing. Two's complement appears only inside the bitwise
 * operators.
 */

use[
    buf_byte,
    buf_cstr_copy,
    buf_new,
    byte_of,
    cstr_addr,
    cstr_at,
    fe_alloc,
    fe_copy,
    fe_tmp_alloc,
    fe_tmp_mark,
    fe_tmp_release,
    from rt
];
use[
    mp_clz,
    mp_ctz,
    mp_get,
    mp_put,
    mpn_add_1,
    mpn_add_n,
    mpn_and_n,
    mpn_cmp,
    mpn_copyi,
    mpn_div_qr,
    mpn_div_qr_itch,
    mpn_get_str10,
    mpn_ior_n,
    mpn_lshift,
    mpn_mul,
    mpn_mul_1,
    mpn_mul_itch,
    mpn_mul_n,
    mpn_mul_n_itch,
    mpn_neg,
    mpn_normalized_size,
    mpn_rshift,
    mpn_set_str10,
    mpn_sub_1,
    mpn_sub_n,
    mpn_xor_n,
    mpn_zero,
    from mpn
];

const BI_MAXLIMBS: i64 = 2097152; // 2^27 bits (16 MB a value): a memory guard, not a language limit

// the limb array of b
func bi_d[b: i64] return[i64] {
    return b +% 24;
}

func bi_used[b: i64] return[i64] {
    @unsafe {
        return deref[bitcast[b +% 8, rawptr], i64];
    };
}

export func bi_sign[b: i64] return[i64] {
    @unsafe {
        return deref[bitcast[b, rawptr], i64];
    };
}

func bi_set_used[b: i64, n: i64] {
    @unsafe {
        set deref[bitcast[b +% 8, rawptr], i64] = n;
    };
}

export func bi_alloc[cap: i64] return[i64] {
    @unsafe {
        mut c: i64 = cap;
        if[c < 1] {
            set c = 1;
        };
        expr b                                   = fe_alloc[24 +% c *% 8];
        set deref[bitcast[b, rawptr], i64]       = 0;
        set deref[bitcast[b +% 8, rawptr], i64]  = 0;
        set deref[bitcast[b +% 16, rawptr], i64] = c;
        return b;
    };
}

// limb i as an i64 bit pattern (0 past the used limbs)
export func bi_limb[b: i64, i: i64] return[i64] {
    if[i >= bi_used[b]] {
        return 0;
    };
    return mp_get[bi_d[b], i] as[truncate, i64];
}

// drop leading zero limbs; zero is never negative
export func bi_norm[b: i64] return[i64] {
    @unsafe {
        expr n = mpn_normalized_size[bi_d[b], bi_used[b]];
        bi_set_used[b, n];
        if[n == 0] {
            set deref[bitcast[b, rawptr], i64] = 0;
        };
        return b;
    };
}

export func bi_from[v: i64] return[i64] {
    @unsafe {
        expr b = bi_alloc[1];
        if[v == 0] {
            return b;
        };
        mut m: u64 = v as[truncate, u64];
        if[v < 0] {
            set deref[bitcast[b, rawptr], i64] = 1;
            set m                              = 0 -% m; // exact for i64 MIN too
        };
        mp_put[bi_d[b], 0, m];
        bi_set_used[b, 1];
        return b;
    };
}

// a non-negative bigint of the limbs at p[n] (copied, normalized)
func bi_of_limbs[p: i64, n: i64] return[i64] {
    expr r = bi_alloc[n];
    mpn_copyi[bi_d[r], p, n];
    bi_set_used[r, n];
    return bi_norm[r];
}

export func bi_is_zero[a: i64] return[i64] {
    if[bi_used[a] == 0] {
        return 1;
    };
    return 0;
}

export func bi_neg[a: i64] return[i64] {
    @unsafe {
        expr n = bi_used[a];
        expr b = bi_alloc[n];
        fe_copy[bi_d[b], bi_d[a], n *% 8];
        bi_set_used[b, n];
        if[n != 0] {
            set deref[bitcast[b, rawptr], i64] = 1 -% bi_sign[a];
        };
        return b;
    };
}

// |a| vs |b|: -1, 0, 1
export func bi_cmp_mag[a: i64, b: i64] return[i64] {
    expr na = bi_used[a];
    expr nb = bi_used[b];
    if[na != nb] {
        if[na < nb] {
            return 0 -% 1;
        };
        return 1;
    };
    return mpn_cmp[bi_d[a], bi_d[b], na];
}

export func bi_cmp[a: i64, b: i64] return[i64] {
    expr sa = bi_sign[a];
    expr sb = bi_sign[b];
    if[sa != sb] {
        if[sa == 1] {
            return 0 -% 1;
        };
        return 1;
    };
    expr m = bi_cmp_mag[a, b];
    if[sa == 1] {
        return 0 -% m;
    };
    return m;
}

// |a| + |b|
export func bi_add_mag[a: i64, b: i64] return[i64] {
    mut x: i64 = a;
    mut y: i64 = b;
    if[bi_used[y] > bi_used[x]] {
        set x = b;
        set y = a;
    };
    expr nx = bi_used[x];
    expr ny = bi_used[y];
    expr r  = bi_alloc[nx +% 1];
    expr cy = mpn_add_n[bi_d[r], bi_d[x], bi_d[y], ny];
    mp_put[bi_d[r], nx, mpn_add_1[bi_d[r] +% ny *% 8, bi_d[x] +% ny *% 8, nx -% ny, cy]];
    bi_set_used[r, nx +% 1];
    return bi_norm[r];
}

// |a| - |b| with |a| >= |b|
export func bi_sub_mag[a: i64, b: i64] return[i64] {
    expr na = bi_used[a];
    expr nb = bi_used[b];
    expr r  = bi_alloc[na];
    expr bw = mpn_sub_n[bi_d[r], bi_d[a], bi_d[b], nb];
    mpn_sub_1[bi_d[r] +% nb *% 8, bi_d[a] +% nb *% 8, na -% nb, bw];
    bi_set_used[r, na];
    return bi_norm[r];
}

export func bi_with_sign[r: i64, s: i64] return[i64] {
    @unsafe {
        if[bi_used[r] != 0] {
            set deref[bitcast[r, rawptr], i64] = s;
        };
        return r;
    };
}

export func bi_add[a: i64, b: i64] return[i64] {
    if[bi_sign[a] == bi_sign[b]] {
        return bi_with_sign[bi_add_mag[a, b], bi_sign[a]];
    };
    expr m = bi_cmp_mag[a, b];
    if[m == 0] {
        return bi_from[0];
    };
    if[m > 0] {
        return bi_with_sign[bi_sub_mag[a, b], bi_sign[a]];
    };
    return bi_with_sign[bi_sub_mag[b, a], bi_sign[b]];
}

export func bi_sub[a: i64, b: i64] return[i64] {
    expr sb = 1 -% bi_sign[b]; // the sign of -b (as if b were nonzero)
    if[bi_used[b] == 0] {
        return bi_add[a, b];
    };
    if[bi_sign[a] == sb] {
        return bi_with_sign[bi_add_mag[a, b], sb];
    };
    expr m = bi_cmp_mag[a, b];
    if[m == 0] {
        return bi_from[0];
    };
    if[m > 0] {
        return bi_with_sign[bi_sub_mag[a, b], bi_sign[a]];
    };
    return bi_with_sign[bi_sub_mag[b, a], sb];
}

export func bi_mul[a: i64, b: i64] return[i64] {
    @unsafe {
        mut x: i64 = a;
        mut y: i64 = b;
        if[bi_used[y] > bi_used[x]] {
            set x = b;
            set y = a;
        };
        expr nx = bi_used[x];
        expr ny = bi_used[y];
        if[ny == 0] {
            return bi_from[0];
        };
        expr r  = bi_alloc[nx +% ny];
        expr mk = fe_tmp_mark[];
        mpn_mul[bi_d[r], bi_d[x], nx, bi_d[y], ny, fe_tmp_alloc[mpn_mul_itch[nx, ny] *% 8]];
        fe_tmp_release[mk];
        bi_set_used[r, nx +% ny];
        if[bi_sign[a] != bi_sign[b]] {
            set deref[bitcast[r, rawptr], i64] = 1;
        };
        return bi_norm[r];
    };
}

// bits in |a| (0 for zero)
export func bi_bits[a: i64] return[i64] {
    expr n = bi_used[a];
    if[n == 0] {
        return 0;
    };
    return n *% 64 -% mp_clz[mp_get[bi_d[a], n -% 1]];
}

// quotient truncated toward zero; the remainder (bi_rem) takes a's sign,
// as i64 / and % do. b must be nonzero.
mut G_bi_rem: i64 = 0;

export func bi_divmod[a: i64, b: i64] return[i64] {
    expr na = bi_used[a];
    expr nb = bi_used[b];
    if[bi_cmp_mag[a, b] < 0] {
        set G_bi_rem = bi_with_sign[bi_of_limbs[bi_d[a], na], bi_sign[a]];
        return bi_from[0];
    };
    expr q  = bi_alloc[na -% nb +% 1];
    expr r  = bi_alloc[nb];
    expr mk = fe_tmp_mark[];
    expr t  = fe_tmp_alloc[mpn_div_qr_itch[na, nb] *% 8];
    mpn_div_qr[bi_d[q], bi_d[r], bi_d[a], na, bi_d[b], nb, t];
    fe_tmp_release[mk];
    bi_set_used[q, na -% nb +% 1];
    bi_set_used[r, nb];
    bi_norm[q];
    bi_norm[r];
    if[bi_sign[a] != bi_sign[b]] {
        bi_with_sign[q, 1];
    };
    set G_bi_rem = bi_with_sign[r, bi_sign[a]];
    return q;
}

export func bi_rem[] return[i64] {
    return G_bi_rem;
}

// |a| * 2^k with a's sign; 0 (not a bigint) past BI_MAXLIMBS
export func bi_shl[a: i64, k: i64] return[i64] {
    @unsafe {
        expr na = bi_used[a];
        if[na == 0] {
            return bi_from[0];
        };
        expr lw = k / 64;
        expr bw = k % 64;
        if[na +% lw > BI_MAXLIMBS] {
            return 0; // too large: the caller reports S053
        };
        expr r = bi_alloc[na +% lw +% 1];
        if[bw == 0] {
            mpn_copyi[bi_d[r] +% lw *% 8, bi_d[a], na];
        } else {
            mp_put[bi_d[r], na +% lw, mpn_lshift[bi_d[r] +% lw *% 8, bi_d[a], na, bw]];
        };
        bi_set_used[r, na +% lw +% 1];
        set deref[bitcast[r, rawptr], i64] = bi_sign[a];
        return bi_norm[r];
    };
}

// floor(a / 2^k), as an arithmetic shift does
export func bi_shr[a: i64, k: i64] return[i64] {
    expr na = bi_used[a];
    expr lw = k / 64;
    expr bw = k % 64;
    if[lw >= na] {
        if[bi_sign[a] == 1] {
            return bi_from[0 -% 1];
        };
        return bi_from[0];
    };
    expr n        = na -% lw;
    expr r        = bi_alloc[n];
    mut lost: u64 = 0;
    if[bw == 0] {
        mpn_copyi[bi_d[r], bi_d[a] +% lw *% 8, n];
    } else {
        set lost = mpn_rshift[bi_d[r], bi_d[a] +% lw *% 8, n, bw];
    };
    bi_set_used[r, n];
    bi_norm[r];
    if[bi_sign[a] == 0] {
        return r;
    };
    // negative: the magnitude rounds up when any bit shifted out was set
    mut i: i64 = 0;
    limit[i < lw && lost == 0][i +%= 1] {
        set lost = mp_get[bi_d[a], i];
    };
    if[lost != 0] {
        // -(|r| + 1)
        expr r1 = bi_alloc[bi_used[r] +% 1];
        mp_put[bi_d[r1], bi_used[r], mpn_add_1[bi_d[r1], bi_d[r], bi_used[r], 1]];
        bi_set_used[r1, bi_used[r] +% 1];
        return bi_with_sign[bi_norm[r1], 1];
    };
    return bi_with_sign[r, 1];
}

// a in two's complement over w limbs (w > used) at dst, zero-filled memory
func bi_tc_into[dst: i64, a: i64, w: i64] {
    mpn_copyi[dst, bi_d[a], bi_used[a]];
    if[bi_sign[a] == 1] {
        mpn_neg[dst, dst, w];
    };
}

// op: 1 and, 2 or, 3 xor
export func bi_bitwise[a: i64, b: i64, o: i64] return[i64] {
    mut w: i64 = bi_used[a];
    if[bi_used[b] > w] {
        set w = bi_used[b];
    };
    set w +%= 1;
    expr mk = fe_tmp_mark[];
    expr x  = fe_tmp_alloc[w *% 8];
    expr y  = fe_tmp_alloc[w *% 8];
    bi_tc_into[x, a, w];
    bi_tc_into[y, b, w];
    expr r = bi_alloc[w];
    if[o == 1] {
        mpn_and_n[bi_d[r], x, y, w];
    } elif[o == 2] {
        mpn_ior_n[bi_d[r], x, y, w];
    } else {
        mpn_xor_n[bi_d[r], x, y, w];
    };
    fe_tmp_release[mk];
    bi_set_used[r, w];
    if[(mp_get[bi_d[r], w -% 1] >> 63) == 1] {
        mpn_neg[bi_d[r], bi_d[r], w];
        bi_norm[r];
        return bi_with_sign[r, 1];
    };
    return bi_norm[r];
}

/*
 * the fractional part of log2|a| in 16 bits, never above the true value
 * (|a| >= 2): the top 32 bits of |a| as x in [1, 2), then 16 rounds of
 * squaring, each a binary digit. Truncation only lowers x, so the result
 * is a lower bound.
 */
func bi_log2_frac16[a: i64] return[i64] {
    expr b     = bi_bits[a];
    mut x: u64 = 0;
    if[b <= 32] {
        set x = mp_get[bi_d[a], 0] << ((32 -% b) as u64);
    } else {
        expr p   = b -% 32;
        expr li  = p / 64;
        expr off = p % 64;
        set x    = mp_get[bi_d[a], li] >> (off as u64);
        if[off > 32 && li +% 1 < bi_used[a]] {
            set x = x | (mp_get[bi_d[a], li +% 1] << ((64 -% off) as u64));
        };
        set x = x & 4294967295;
    };
    mut f: i64 = 0;
    mut i: i64 = 0;
    limit[i < 16][i +%= 1] {
        set x = (x *% x) >> 31;
        set f = f << 1;
        if[x >= 4294967296] {
            set x = x >> 1;
            set f = f | 1;
        };
    };
    return f;
}

// a^e for a small e; 0 when the result would pass BI_MAXLIMBS. The
// squarings live in scratch; only the result reaches the arena.
export func bi_pow[a: i64, e: i64] return[i64] {
    expr na = bi_used[a];
    if[e == 0] {
        return bi_from[1];
    };
    if[na == 0] {
        return bi_from[0];
    };
    // |a|^e has between (bits(a) - 1) * e and bits(a) * e bits: refuse
    // early only when the lower bound is over
    if[bi_bits[a] > 1] {
        // e * log2|a| bits at least: e (bits - 1) + e frac / 2^16
        expr lo = (bi_bits[a] -% 1) *% e +% ((e *% bi_log2_frac16[a]) >> 16);
        if[lo / 64 > BI_MAXLIMBS] {
            return 0;
        };
    };
    if[bi_bits[a] == 1] {
        // |a| == 1
        expr one = bi_from[1];
        if[bi_sign[a] == 1 && (e & 1) == 1] {
            return bi_with_sign[one, 1];
        };
        return one;
    };
    // every buffer holds any product the loop allows (at most
    // BI_MAXLIMBS + 1 limbs), and no more than the result can need
    mut cap: i64 = (bi_bits[a] *% e) / 64 +% 2;
    if[cap > BI_MAXLIMBS +% 2] {
        set cap = BI_MAXLIMBS +% 2;
    };
    expr mk     = fe_tmp_mark[];
    mut rp: i64 = fe_tmp_alloc[cap *% 8];
    mut bp: i64 = fe_tmp_alloc[cap *% 8];
    mut tp: i64 = fe_tmp_alloc[cap *% 8];
    expr sp     = fe_tmp_alloc[mpn_mul_itch[cap, cap] *% 8];
    mpn_copyi[bp, bi_d[a], na];
    mut bn: i64 = na;
    mp_put[rp, 0, 1];
    mut rn: i64 = 1;
    mut k: i64  = e;
    limit[k > 0] {
        if[(k & 1) == 1] {
            // a product of rn + bn limbs has at least rn + bn - 1
            if[rn +% bn -% 1 > BI_MAXLIMBS] {
                fe_tmp_release[mk];
                return 0;
            };
            if[rn >= bn] {
                mpn_mul[tp, rp, rn, bp, bn, sp];
            } else {
                mpn_mul[tp, bp, bn, rp, rn, sp];
            };
            set rn  = mpn_normalized_size[tp, rn +% bn];
            expr sw = rp;
            set rp  = tp;
            set tp  = sw;
        };
        set k = k >> 1;
        if[k > 0] {
            // a set bit remains, so this square divides the result
            if[bn +% bn -% 1 > BI_MAXLIMBS] {
                fe_tmp_release[mk];
                return 0;
            };
            mpn_mul[tp, bp, bn, bp, bn, sp];
            set bn  = mpn_normalized_size[tp, bn +% bn];
            expr sw = bp;
            set bp  = tp;
            set tp  = sw;
        };
    };
    if[rn > BI_MAXLIMBS] {
        fe_tmp_release[mk];
        return 0;
    };
    expr r = bi_of_limbs[rp, rn];
    fe_tmp_release[mk];
    if[bi_sign[a] == 1 && (e & 1) == 1] {
        return bi_with_sign[r, 1];
    };
    return r;
}

// does a fit an integer of the given width and signedness?
export func bi_fits[a: i64, bits: i64, sgn: i64] return[i64] {
    if[sgn == 0] {
        if[bi_sign[a] == 1] {
            return 0;
        };
        if[bi_bits[a] <= bits] {
            return 1;
        };
        return 0;
    };
    // -2^(bits-1) <= a < 2^(bits-1)
    if[bi_sign[a] == 0] {
        if[bi_bits[a] <= bits -% 1] {
            return 1;
        };
        return 0;
    };
    // |a| <= 2^(bits-1): fewer bits, or exactly that power of two
    expr nb = bi_bits[a];
    if[nb < bits] {
        return 1;
    };
    if[nb == bits && bi_low_zero_bits[a] == bits -% 1] {
        return 1;
    };
    return 0;
}

// trailing zero bits of |a| (0 for zero)
func bi_low_zero_bits[a: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < bi_used[a]][i +%= 1] {
        expr l = mp_get[bi_d[a], i];
        if[l != 0] {
            return i *% 64 +% mp_ctz[l];
        };
    };
    return 0;
}

// a reduced to an integer of the given width and signedness, as the
// wrapping operators do: two's complement, keep the low bits, read back
export func bi_wrap[a: i64, bits: i64, sgn: i64] return[i64] {
    if[bits <= 0] {
        return bi_from[0];
    };
    if[bits > BI_MAXLIMBS *% 64] {
        // a width past any value: non-negative values, and negative
        // ones of a signed type, stay as they are; -|a| mod 2^bits
        // cannot be held (0, the caller reports it)
        if[bi_sign[a] == 1 && sgn == 0] {
            return 0;
        };
        return bi_add[a, bi_from[0]];
    };
    expr w     = (bits +% 63) / 64;
    expr r     = bi_alloc[w];
    expr na    = bi_used[a];
    mut n: i64 = na;
    if[n > w] {
        set n = w;
    };
    mpn_copyi[bi_d[r], bi_d[a], n];
    if[bi_sign[a] == 1] {
        // -|a| mod 2^(64w): negate the low w limbs (higher limbs vanish)
        mpn_neg[bi_d[r], bi_d[r], w];
    };
    expr top = bits -% (w -% 1) *% 64; // 1..64 bits used in the top limb
    if[top < 64] {
        expr mask = ((1 as u64) << (top as u64)) -% 1;
        mp_put[bi_d[r], w -% 1, mp_get[bi_d[r], w -% 1] & mask];
    };
    bi_set_used[r, w];
    if[sgn == 1 && ((mp_get[bi_d[r], w -% 1] >> ((top -% 1) as u64)) & 1) == 1] {
        // negative: sign-extend to w limbs, then take the magnitude
        if[top < 64] {
            expr ext = ~(((1 as u64) << (top as u64)) -% 1);
            mp_put[bi_d[r], w -% 1, mp_get[bi_d[r], w -% 1] | ext];
        };
        mpn_neg[bi_d[r], bi_d[r], w];
        bi_norm[r];
        return bi_with_sign[r, 1];
    };
    return bi_norm[r];
}

// k when a == 2^k, else -1
export func bi_pow2_exp[a: i64] return[i64] {
    if[bi_used[a] == 0 || bi_sign[a] == 1] {
        return 0 -% 1;
    };
    expr k = bi_low_zero_bits[a];
    if[k == bi_bits[a] -% 1] {
        return k;
    };
    return 0 -% 1;
}

// the low 64 bits as an i64 (exact when it fits i64 or u64)
export func bi_to_i64[a: i64] return[i64] {
    expr v = bi_limb[a, 0];
    if[bi_sign[a] == 1] {
        return 0 -% v;
    };
    return v;
}

/*
 * ─── decimal text ───────────────────────────────────────────────────────
 *
 * Above BI_TXT_T limbs both directions divide and conquer over the powers
 * P[i] = 10^(19 2^i) (P[0] one limb, each the square of the one before):
 * printing splits x = q P[i] + r and prints r padded to exactly 19 2^i
 * digits; reading joins hi P[i] + lo. With Burnikel-Ziegler division and
 * Toom-3 products that is subquadratic, where digit by digit is n^2.
 */

const BI_TXT_T: i64 = 40;
const BI_TEN19: u64 = 10000000000000000000;

mut G_pw: i64     = 0; // the powers' limb arrays (scratch), by level
mut G_pwn: i64    = 0; // their limb counts
mut G_pwtop: i64  = 0; // levels built
mut G_txt: i64    = 0; // the digit buffer being written
mut G_txt_at: i64 = 0;

func bi_pw[i: i64] return[i64] {
    @unsafe {
        return deref[bitcast[G_pw +% i *% 8, rawptr], i64];
    };
}

func bi_pwn[i: i64] return[i64] {
    @unsafe {
        return deref[bitcast[G_pwn +% i *% 8, rawptr], i64];
    };
}

// P[0..] in scratch while P[top]'s square could still be at most `maxn`
// limbs (callers' mark covers them)
func bi_powers[maxn: i64] {
    @unsafe {
        set G_pw  = fe_tmp_alloc[64 *% 8];
        set G_pwn = fe_tmp_alloc[64 *% 8];
        expr p0   = fe_tmp_alloc[8];
        mp_put[p0, 0, BI_TEN19];
        set deref[bitcast[G_pw, rawptr], i64]  = p0;
        set deref[bitcast[G_pwn, rawptr], i64] = 1;
        set G_pwtop                            = 0;
        limit[2 *% bi_pwn[G_pwtop] -% 1 <= maxn] {
            expr pn = bi_pwn[G_pwtop];
            expr sq = fe_tmp_alloc[2 *% pn *% 8];
            expr mk = fe_tmp_mark[];
            mpn_mul_n[sq, bi_pw[G_pwtop], bi_pw[G_pwtop], pn, fe_tmp_alloc[mpn_mul_n_itch[pn] *% 8]];
            fe_tmp_release[mk];
            set G_pwtop +%= 1;
            set deref[bitcast[G_pw +% G_pwtop *% 8, rawptr], i64]  = sq;
            set deref[bitcast[G_pwn +% G_pwtop *% 8, rawptr], i64] = mpn_normalized_size[sq, 2 *% pn];
        };
    };
}

func bi_txt_put[c: i64] {
    @unsafe {
        set deref[bitcast[G_txt +% G_txt_at, rawptr], u8] = c as u8;
        set G_txt_at +%= 1;
    };
}

// the digits of xp[xn], at least pad of them (leading zeros)
func bi_txt_base[xp: i64, xn: i64, pad: i64] {
    @unsafe {
        expr n       = mpn_normalized_size[xp, xn];
        expr mk      = fe_tmp_mark[];
        mut len: i64 = 0;
        mut dg: i64  = 0;
        if[n > 0] {
            expr cp = fe_tmp_alloc[n *% 8];
            mpn_copyi[cp, xp, n];
            set dg  = fe_tmp_alloc[20 *% n +% 1];
            set len = mpn_get_str10[dg, cp, n];
        };
        mut z: i64 = pad -% len;
        limit[z > 0][z -%= 1] {
            bi_txt_put[48];
        };
        mut i: i64 = 0;
        limit[i < len][i +%= 1] {
            bi_txt_put[deref[bitcast[dg +% i, rawptr], u8] as i64];
        };
        fe_tmp_release[mk];
    };
}

// x < P[i + 1]; pad 0 for the leading part, else exactly pad = 2 * 19 2^i
// digits are owed
func bi_txt_rec[xp: i64, xn: i64, lv: i64, pad: i64] {
    expr n     = mpn_normalized_size[xp, xn];
    mut i: i64 = lv;
    if[pad == 0] {
        // the leading part: skip the powers above it
        limit[i >= 0 && (n < bi_pwn[i] || (n == bi_pwn[i] && mpn_cmp[xp, bi_pw[i], n] < 0))][i -%= 1] {
        };
    };
    if[i < 0 || n < BI_TXT_T] {
        bi_txt_base[xp, n, pad];
        return;
    };
    expr di = 19 << i;
    expr pn = bi_pwn[i];
    if[n < pn] {
        // owed digits but x < P[i]: its high half is all zeros
        mut z: i64 = pad -% di;
        limit[z > 0][z -%= 1] {
            bi_txt_put[48];
        };
        bi_txt_rec[xp, n, i -% 1, di];
        return;
    };
    expr mk = fe_tmp_mark[];
    expr qn = n -% pn +% 1;
    expr q  = fe_tmp_alloc[qn *% 8];
    expr r  = fe_tmp_alloc[pn *% 8];
    expr m2 = fe_tmp_mark[];
    mpn_div_qr[q, r, xp, n, bi_pw[i], pn, fe_tmp_alloc[mpn_div_qr_itch[n, pn] *% 8]];
    fe_tmp_release[m2];
    mut qpad: i64 = 0;
    if[pad > 0] {
        set qpad = pad -% di;
    };
    bi_txt_rec[q, qn, i -% 1, qpad];
    bi_txt_rec[r, pn, i -% 1, di];
    fe_tmp_release[mk];
}

// decimal text, with a leading '-' when negative
export func bi_text[a: i64] return[cstr] {
    @unsafe {
        expr n = bi_used[a];
        if[n == 0] {
            return "0";
        };
        expr mk      = fe_tmp_mark[];
        set G_txt    = fe_tmp_alloc[20 *% n +% 1];
        set G_txt_at = 0;
        if[n < BI_TXT_T] {
            bi_txt_base[bi_d[a], n, 0];
        } else {
            bi_powers[n];
            bi_txt_rec[bi_d[a], n, G_pwtop, 0];
        };
        expr out = buf_new[G_txt_at +% 2];
        if[bi_sign[a] == 1] {
            buf_byte[out, 45];
        };
        mut i: i64 = 0;
        limit[i < G_txt_at][i +%= 1] {
            buf_byte[out, deref[bitcast[G_txt +% i, rawptr], u8] as i64];
        };
        fe_tmp_release[mk];
        return cstr_at[buf_cstr_copy[out]];
    };
}

// "0x" and the hex digits of |a| (linear: the form for wide constants)
export func bi_hex[a: i64] return[i64] {
    expr n = bi_used[a];
    if[n == 0] {
        return cstr_addr["0x0"];
    };
    expr nd  = (bi_bits[a] +% 3) / 4;
    expr out = buf_new[nd +% 3];
    buf_byte[out, 48];
    buf_byte[out, 120];
    mut i: i64 = nd -% 1;
    limit[i >= 0][i -%= 1] {
        expr d = ((mp_get[bi_d[a], i / 16] >> (((i % 16) *% 4) as u64)) & 15) as i64;
        if[d < 10] {
            buf_byte[out, 48 +% d];
        } else {
            buf_byte[out, 87 +% d];
        };
    };
    return buf_cstr_copy[out];
}

// rp = the decimal digits s[len] (ASCII digits only), divide and conquer
// above 40 limbs' worth; rp holds len / 19 + 4 limbs. The limb count out.
func bi_dec_rec[rp: i64, s: i64, len: i64] return[i64] {
    if[len <= 19 *% BI_TXT_T] {
        return mpn_set_str10[rp, s, len];
    };
    // the largest level whose 19 2^i digits leave a nonempty high part
    mut i: i64 = G_pwtop;
    limit[i > 0 && (19 << i) >= len][i -%= 1] {
    };
    expr di     = 19 << i;
    expr mk     = fe_tmp_mark[];
    expr hp     = fe_tmp_alloc[((len -% di) / 19 +% 4) *% 8];
    expr lp     = fe_tmp_alloc[(di / 19 +% 4) *% 8];
    expr hn     = bi_dec_rec[hp, s, len -% di];
    expr ln     = bi_dec_rec[lp, s +% (len -% di), di];
    expr pn     = bi_pwn[i];
    mut rn: i64 = 0;
    if[hn > 0] {
        expr t = fe_tmp_alloc[mpn_mul_itch[hn +% pn, hn +% pn] *% 8];
        if[hn >= pn] {
            mpn_mul[rp, hp, hn, bi_pw[i], pn, t];
        } else {
            mpn_mul[rp, bi_pw[i], pn, hp, hn, t];
        };
        set rn = hn +% pn;
    };
    // + lo
    if[ln > rn] {
        mpn_zero[rp +% rn *% 8, ln -% rn];
        set rn = ln;
    };
    expr cy = mpn_add_n[rp, rp, lp, ln];
    mp_put[rp, rn, mpn_add_1[rp +% ln *% 8, rp +% ln *% 8, rn -% ln, cy]];
    fe_tmp_release[mk];
    return mpn_normalized_size[rp, rn +% 1];
}

// the value of digit c in radix, or -1
func bi_digit[c: i64, radix: i64] return[i64] {
    mut d: i64 = 0 -% 1;
    if[c >= 48 && c <= 57] {
        set d = c -% 48;
    } elif[c >= 97 && c <= 102] {
        set d = c -% 87;
    } elif[c >= 65 && c <= 70] {
        set d = c -% 55;
    };
    if[d >= radix] {
        return 0 -% 1;
    };
    return d;
}

// the digits of p[k, n) in radix 2, 8 or 16, packed straight into limbs
// from the least significant end
func bi_parse_pow2[p: i64, n: i64, k: i64, radix: i64] return[i64] {
    @unsafe {
        mut b: i64 = 4;
        if[radix == 2] {
            set b = 1;
        } elif[radix == 8] {
            set b = 3;
        };
        expr r       = bi_alloc[((n -% k) *% b) / 64 +% 2];
        mut pos: i64 = 0;
        mut j: i64   = n -% 1;
        limit[j >= k][j -%= 1] {
            expr d = bi_digit[deref[bitcast[p +% j, rawptr], u8] as i64, radix];
            if[d >= 0] {
                expr li  = pos / 64;
                expr off = pos % 64;
                mp_put[bi_d[r], li, mp_get[bi_d[r], li] | ((d as u64) << (off as u64))];
                if[off +% b > 64] {
                    mp_put[bi_d[r], li +% 1, (d as u64) >> ((64 -% off) as u64)];
                };
                set pos +%= b;
            };
        };
        bi_set_used[r, pos / 64 +% 1];
        return bi_norm[r];
    };
}

// a literal's value: decimal, 0x, 0b, 0o, with '_' separators (skipped,
// like any byte that is not a digit of the radix)
export func bi_parse[p: i64, n: i64] return[i64] {
    @unsafe {
        mut k: i64     = 0;
        mut radix: i64 = 10;
        mut per: i64   = 19; // digits per limb-sized chunk: radix^per < 2^64
        if[n > 2 && byte_of[p] == '0' as i64] {
            expr c1 = deref[bitcast[p +% 1, rawptr], u8] as i64;
            if[c1 == 120 || c1 == 88] {
                set radix = 16;
                set per   = 15;
                set k     = 2;
            } elif[c1 == 98 || c1 == 66] {
                set radix = 2;
                set per   = 63;
                set k     = 2;
            } elif[c1 == 111 || c1 == 79] {
                set radix = 8;
                set per   = 21;
                set k     = 2;
            };
        };
        if[radix != 10] {
            return bi_parse_pow2[p, n, k, radix];
        };
        // long decimal: gather the digits, then divide and conquer
        if[n -% k > 19 *% BI_TXT_T] {
            expr mk    = fe_tmp_mark[];
            expr dg    = fe_tmp_alloc[n];
            mut c: i64 = 0;
            mut j: i64 = k;
            limit[j < n][j +%= 1] {
                expr ch = deref[bitcast[p +% j, rawptr], u8] as i64;
                if[ch >= 48 && ch <= 57] {
                    set deref[bitcast[dg +% c, rawptr], u8] = ch as u8;
                    set c +%= 1;
                };
            };
            bi_powers[c / 19 +% 2];
            expr r2 = bi_alloc[c / 19 +% 6];
            bi_set_used[r2, bi_dec_rec[bi_d[r2], dg, c]];
            fe_tmp_release[mk];
            return bi_norm[r2];
        };
        // every digit adds at most 4 bits
        expr r     = bi_alloc[(n *% 4) / 64 +% 2];
        mut m: i64 = 0;
        limit[k < n] {
            mut chunk: u64 = 0;
            mut mul: u64   = 1;
            mut got: i64   = 0;
            limit[got < per && k < n][k +%= 1] {
                expr d = bi_digit[deref[bitcast[p +% k, rawptr], u8] as i64, radix];
                if[d >= 0] {
                    set chunk = chunk *% (radix as u64) +% (d as u64);
                    set mul   = mul *% (radix as u64);
                    set got +%= 1;
                };
            };
            if[got > 0] {
                expr cy = mpn_mul_1[bi_d[r], bi_d[r], m, mul];
                if[cy != 0] {
                    mp_put[bi_d[r], m, cy];
                    set m +%= 1;
                };
                expr c2 = mpn_add_1[bi_d[r], bi_d[r], m, chunk];
                if[c2 != 0] {
                    mp_put[bi_d[r], m, c2];
                    set m +%= 1;
                };
            };
        };
        bi_set_used[r, m];
        return bi_norm[r];
    };
}
