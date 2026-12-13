/*
 * compiler/core/mpn.sig — the limb layer of the arbitrary-precision integers (book 2.2.5.3, 29.14).
 *
 * Natural numbers as arrays of u64 limbs, least significant first, the same
 * layout as sigil's int<N> band (sigil_wide.c). Every function works on
 * caller-owned memory and never allocates: pointers are i64 addresses,
 * counts are limbs. Signs, sizes and wrapping at N bits live one layer up
 * (bigint.sig for compile time, the sigIL prelude for run time).
 *
 * Naming and contracts follow the classic mpn convention:
 *   rp may equal ap (and bp) where noted "in place"; n >= 1 unless noted.
 *
 * Algorithms: schoolbook add/sub/mul, Knuth vol. 2 4.3.1 Algorithm D for
 * division with a 128/64 step from Hacker's Delight (divlu). Subquadratic
 * tiers (Karatsuba, Toom-3, Burnikel-Ziegler) come later, dispatched from
 * mpn_mul / mpn_div_qr by size.
 *
 * The stage-0 compiler has no high-half multiply, so mp_umul_hi builds it
 * from 32-bit partial products; it is the one place to switch to umulh.
 */

const MP_M32: u64 = 4294967295;
const MP_B32: u64 = 4294967296;
const MP_MAX: u64 = 18446744073709551615;

// ─── limb access ────────────────────────────────────────────────────────

export func mp_get[p: i64, i: i64] return[u64] {
    @unsafe {
        return deref[bitcast[p +% i *% 8, rawptr], u64];
    };
}

export func mp_put[p: i64, i: i64, v: u64] {
    @unsafe {
        set deref[bitcast[p +% i *% 8, rawptr], u64] = v;
    };
}

export func mpn_zero[rp: i64, n: i64] {
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        mp_put[rp, i, 0];
    };
}

// rp = ap; copies upward (rp <= ap may overlap)
export func mpn_copyi[rp: i64, ap: i64, n: i64] {
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        mp_put[rp, i, mp_get[ap, i]];
    };
}

// n without its high zero limbs (n >= 0)
export func mpn_normalized_size[ap: i64, n: i64] return[i64] {
    mut k: i64 = n;
    limit[k > 0 && mp_get[ap, k -% 1] == 0][k -%= 1] {
    };
    return k;
}

// ─── single limbs ───────────────────────────────────────────────────────

// leading zero bits of x (64 for 0)
export func mp_clz[x: u64] return[i64] {
    if[x == 0] {
        return 64;
    };
    mut v: u64 = x;
    mut n: i64 = 0;
    if[(v >> 32) == 0] {
        set n +%= 32;
        set v = v << 32;
    };
    if[(v >> 48) == 0] {
        set n +%= 16;
        set v = v << 16;
    };
    if[(v >> 56) == 0] {
        set n +%= 8;
        set v = v << 8;
    };
    if[(v >> 60) == 0] {
        set n +%= 4;
        set v = v << 4;
    };
    if[(v >> 62) == 0] {
        set n +%= 2;
        set v = v << 2;
    };
    if[(v >> 63) == 0] {
        set n +%= 1;
    };
    return n;
}

// trailing zero bits of x (64 for 0)
export func mp_ctz[x: u64] return[i64] {
    if[x == 0] {
        return 64;
    };
    // isolate the lowest set bit; its index is 63 - clz
    return 63 -% mp_clz[x & (0 -% x)];
}

export func mp_popcount[x: u64] return[i64] {
    mut v: u64 = x;
    set v      = v -% ((v >> 1) & 6148914691236517205);
    set v      = (v & 3689348814741910323) +% ((v >> 2) & 3689348814741910323);
    set v      = (v +% (v >> 4)) & 1085102592571150095;
    return ((v *% 72340172838076673) >> 56) as i64;
}

// the high 64 bits of a * b (the low half is a *% b)
export func mp_umul_hi[a: u64, b: u64] return[u64] {
    expr al  = a & MP_M32;
    expr ah  = a >> 32;
    expr bl  = b & MP_M32;
    expr bh  = b >> 32;
    expr ll  = al *% bl;
    expr lh  = al *% bh;
    expr hl  = ah *% bl;
    expr hh  = ah *% bh;
    expr mid = (ll >> 32) +% (lh & MP_M32) +% hl; // <= 2^64 - 1
    return hh +% (lh >> 32) +% (mid >> 32);
}

// (u1:u0) / d for a normalized d (top bit set) and u1 < d: the quotient,
// with the remainder in G_mp_rem (Hacker's Delight divlu, 32-bit digits)
mut G_mp_rem: u64 = 0;

export func mp_udiv_qrnnd[u1: u64, u0: u64, d: u64] return[u64] {
    expr dh       = d >> 32;
    expr dl       = d & MP_M32;
    expr u0h      = u0 >> 32;
    expr u0l      = u0 & MP_M32;
    mut q1: u64   = u1 / dh;
    mut rhat: u64 = u1 -% q1 *% dh;
    limit[q1 >= MP_B32 || q1 *% dl > ((rhat << 32) | u0h)] {
        set q1 -%= 1;
        set rhat +%= dh;
        if[rhat >= MP_B32] {
            break;
        };
    };
    expr u21    = ((u1 << 32) | u0h) -% q1 *% d;
    mut q0: u64 = u21 / dh;
    set rhat    = u21 -% q0 *% dh;
    limit[q0 >= MP_B32 || q0 *% dl > ((rhat << 32) | u0l)] {
        set q0 -%= 1;
        set rhat +%= dh;
        if[rhat >= MP_B32] {
            break;
        };
    };
    set G_mp_rem = ((u21 << 32) | u0l) -% q0 *% d;
    return (q1 << 32) | q0;
}

// 1 when a < b (unsigned), else 0
export func mp_lt[a: u64, b: u64] return[u64] {
    if[a < b] {
        return 1;
    };
    return 0;
}

// ─── add / sub ──────────────────────────────────────────────────────────

// rp = ap + bp over n limbs (in place), the carry out (0 / 1)
export func mpn_add_n[rp: i64, ap: i64, bp: i64, n: i64] return[u64] {
    mut cy: u64 = 0;
    mut i: i64  = 0;
    limit[i < n][i +%= 1] {
        expr a       = mp_get[ap, i];
        expr s       = a +% mp_get[bp, i];
        expr c1: u64 = mp_lt[s, a];
        expr t       = s +% cy;
        expr c2: u64 = mp_lt[t, s];
        mp_put[rp, i, t];
        set cy = c1 | c2;
    };
    return cy;
}

// rp = ap - bp over n limbs (in place), the borrow out (0 / 1)
export func mpn_sub_n[rp: i64, ap: i64, bp: i64, n: i64] return[u64] {
    mut bw: u64 = 0;
    mut i: i64  = 0;
    limit[i < n][i +%= 1] {
        expr a       = mp_get[ap, i];
        expr b       = mp_get[bp, i];
        expr d       = a -% b;
        expr b1: u64 = mp_lt[a, b];
        expr t       = d -% bw;
        expr b2: u64 = mp_lt[d, bw];
        mp_put[rp, i, t];
        set bw = b1 | b2;
    };
    return bw;
}

// rp = ap + b over n limbs (n >= 0, in place), the carry out
export func mpn_add_1[rp: i64, ap: i64, n: i64, b: u64] return[u64] {
    mut cy: u64 = b;
    mut i: i64  = 0;
    limit[i < n][i +%= 1] {
        expr a = mp_get[ap, i];
        expr s = a +% cy;
        mp_put[rp, i, s];
        set cy = mp_lt[s, a];
    };
    return cy;
}

// rp = ap - b over n limbs (n >= 0, in place), the borrow out
export func mpn_sub_1[rp: i64, ap: i64, n: i64, b: u64] return[u64] {
    mut bw: u64 = b;
    mut i: i64  = 0;
    limit[i < n][i +%= 1] {
        expr a = mp_get[ap, i];
        mp_put[rp, i, a -% bw];
        set bw = mp_lt[a, bw];
    };
    return bw;
}

// rp = -ap mod 2^(64n) (in place); 1 when ap was nonzero
export func mpn_neg[rp: i64, ap: i64, n: i64] return[u64] {
    mut bw: u64 = 0;
    mut i: i64  = 0;
    limit[i < n][i +%= 1] {
        expr a = mp_get[ap, i];
        expr t = (0 -% a) -% bw;
        mp_put[rp, i, t];
        if[a != 0 || bw != 0] {
            set bw = 1;
        };
    };
    return bw;
}

// sign of ap - bp over n limbs: -1, 0, 1
export func mpn_cmp[ap: i64, bp: i64, n: i64] return[i64] {
    mut i: i64 = n -% 1;
    limit[i >= 0][i -%= 1] {
        expr a = mp_get[ap, i];
        expr b = mp_get[bp, i];
        if[a != b] {
            if[a < b] {
                return 0 - 1;
            };
            return 1;
        };
    };
    return 0;
}

// ─── multiply ───────────────────────────────────────────────────────────

// rp = ap * b over n limbs (in place), the high limb out
export func mpn_mul_1[rp: i64, ap: i64, n: i64, b: u64] return[u64] {
    mut cy: u64 = 0;
    mut i: i64  = 0;
    limit[i < n][i +%= 1] {
        expr a  = mp_get[ap, i];
        expr lo = a *% b;
        expr hi = mp_umul_hi[a, b];
        expr t  = lo +% cy;
        mp_put[rp, i, t];
        set cy = hi +% mp_lt[t, lo];
    };
    return cy;
}

// rp += ap * b over n limbs, the high limb out
export func mpn_addmul_1[rp: i64, ap: i64, n: i64, b: u64] return[u64] {
    mut cy: u64 = 0;
    mut i: i64  = 0;
    limit[i < n][i +%= 1] {
        expr a  = mp_get[ap, i];
        expr lo = a *% b;
        mut hi  = mp_umul_hi[a, b];
        expr t  = lo +% cy;
        if[t < lo] {
            set hi +%= 1;
        };
        expr r = mp_get[rp, i];
        expr s = r +% t;
        if[s < r] {
            set hi +%= 1;
        };
        mp_put[rp, i, s];
        set cy = hi;
    };
    return cy;
}

// rp -= ap * b over n limbs, the high limb to subtract above rp
export func mpn_submul_1[rp: i64, ap: i64, n: i64, b: u64] return[u64] {
    mut cy: u64 = 0;
    mut i: i64  = 0;
    limit[i < n][i +%= 1] {
        expr a  = mp_get[ap, i];
        expr lo = a *% b;
        mut hi  = mp_umul_hi[a, b];
        expr t  = lo +% cy;
        if[t < lo] {
            set hi +%= 1;
        };
        expr r = mp_get[rp, i];
        if[r < t] {
            set hi +%= 1;
        };
        mp_put[rp, i, r -% t];
        set cy = hi;
    };
    return cy;
}

// rp[an + bn] = ap[an] * bp[bn], an >= bn >= 1; rp overlaps neither
export func mpn_mul_basecase[rp: i64, ap: i64, an: i64, bp: i64, bn: i64] {
    mp_put[rp, an, mpn_mul_1[rp, ap, an, mp_get[bp, 0]]];
    mut j: i64 = 1;
    limit[j < bn][j +%= 1] {
        mp_put[rp, an +% j, mpn_addmul_1[rp +% j *% 8, ap, an, mp_get[bp, j]]];
    };
}

// limbs of scratch mpn_mul_n needs: Toom-3 takes about 8.5 n over its
// recursion, Karatsuba 6 n
export func mpn_mul_n_itch[n: i64] return[i64] {
    return 10 *% n +% 512;
}

// operands of at least this many limbs multiply by Karatsuba
const MP_KARA_T: i64 = 24;
// and from this many by Toom-3
const MP_TOOM3_T: i64 = 120;
const MP_INV3: u64    = 12297829382473034411; // 3^-1 mod 2^64

// limbs of scratch mpn_mul needs for an >= bn
export func mpn_mul_itch[an: i64, bn: i64] return[i64] {
    return 16 *% an +% 512;
}

// rp[xn] = |xp[xn] - yp[yn]| for xn >= yn; 1 when x < y
export func mpn_absdiff[rp: i64, xp: i64, xn: i64, yp: i64, yn: i64] return[i64] {
    mut c: i64 = 0;
    if[mpn_normalized_size[xp +% yn *% 8, xn -% yn] == 0] {
        set c = mpn_cmp[xp, yp, yn];
    } else {
        set c = 1;
    };
    if[c >= 0] {
        expr bw = mpn_sub_n[rp, xp, yp, yn];
        mpn_sub_1[rp +% yn *% 8, xp +% yn *% 8, xn -% yn, bw];
        return 0;
    };
    // x < y: x's limbs above yn are zero
    mpn_sub_n[rp, yp, xp, yn];
    mpn_zero[rp +% yn *% 8, xn -% yn];
    return 1;
}

// rp[2n] = ap[n] * bp[n] by Karatsuba: with a = a1 B^l + a0 (b alike),
// a*b = z2 B^2l + (z0 + z2 - (a1 - a0)(b1 - b0)) B^l + z0. tp is scratch
// (mpn_mul_itch[n, n] limbs); rp overlaps nothing.
export func mpn_kara_n[rp: i64, ap: i64, bp: i64, n: i64, tp: i64] {
    expr l   = n / 2;
    expr h   = n -% l;
    expr da  = tp;
    expr db  = tp +% h *% 8;
    expr z1  = tp +% 2 *% h *% 8;
    expr t   = tp +% 4 *% h *% 8;
    expr rec = tp +% (6 *% h +% 1) *% 8;
    // z0 = a0 b0 at rp[0, 2l), z2 = a1 b1 at rp[2l, 2n)
    mpn_mul_n[rp, ap, bp, l, rec];
    mpn_mul_n[rp +% 2 *% l *% 8, ap +% l *% 8, bp +% l *% 8, h, rec];
    expr sa = mpn_absdiff[da, ap +% l *% 8, h, ap, l];
    expr sb = mpn_absdiff[db, bp +% l *% 8, h, bp, l];
    mpn_mul_n[z1, da, db, h, rec];
    // t[2h + 1] = z0 + z2
    mpn_copyi[t, rp +% 2 *% l *% 8, 2 *% h];
    mp_put[t, 2 *% h, 0];
    expr c0 = mpn_add_n[t, t, rp, 2 *% l];
    mp_put[
        t,
        2 *% h,
        mp_get[t, 2 *% h] +% mpn_add_1[t +% 2 *% l *% 8, t +% 2 *% l *% 8, 2 *% h -% 2 *% l, c0],
    ];
    // the middle term: subtract (a1 - a0)(b1 - b0) when its sign is +
    if[sa == sb] {
        expr bw = mpn_sub_n[t, t, z1, 2 *% h];
        mp_put[t, 2 *% h, mp_get[t, 2 *% h] -% bw];
    } else {
        expr cy = mpn_add_n[t, t, z1, 2 *% h];
        mp_put[t, 2 *% h, mp_get[t, 2 *% h] +% cy];
    };
    // rp += t B^l over the 2n - l limbs from l
    expr span   = 2 *% n -% l;
    mut tn: i64 = 2 *% h +% 1;
    if[tn > span] {
        set tn = span;
    };
    expr c1 = mpn_add_n[rp +% l *% 8, rp +% l *% 8, t, tn];
    mpn_add_1[rp +% (l +% tn) *% 8, rp +% (l +% tn) *% 8, span -% tn, c1];
}

// ─── Toom-3 ─────────────────────────────────────────────────────────────

// rp[n] = rp / 3 for an rp divisible by 3, as a residue mod B^n, so it is
// exact for two's-complement negatives too (GMP divexact_1)
export func mpn_divexact_by3[rp: i64, n: i64] {
    mut c: u64 = 0;
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        expr x  = mp_get[rp, i];
        expr l  = x -% c;
        expr bw = mp_lt[x, c];
        expr q  = l *% MP_INV3;
        mp_put[rp, i, q];
        set c = mp_umul_hi[q, 3] +% bw;
    };
}

// rp[n] = rp >> 1 as a two's-complement value (the sign bit stays)
export func mpn_rshift1_signed[rp: i64, n: i64] {
    expr top = mp_get[rp, n -% 1] >> 63;
    mpn_rshift[rp, rp, n, 1];
    mp_put[rp, n -% 1, mp_get[rp, n -% 1] | (top << 63)];
}

// rp[rn] += xp[xn] B^off, the part past rn dropped (zero in every use)
func mpn_add_at[rp: i64, rn: i64, off: i64, xp: i64, xn: i64] {
    mut len: i64 = xn;
    if[off +% len > rn] {
        set len = rn -% off;
    };
    expr cy = mpn_add_n[rp +% off *% 8, rp +% off *% 8, xp, len];
    mpn_add_1[rp +% (off +% len) *% 8, rp +% (off +% len) *% 8, rn -% off -% len, cy];
}

// the three evaluations of a = a2 x^2 + a1 x + a0 (x = B^k, a2 of s limbs)
// Toom-3 needs: e1 = a(1), em1 = |a(-1)|, em2 = |a(-2)|, each k + 1 limbs,
// and the signs of a(-1), a(-2) as 1 + 2 * (bit); w is k + 1 limbs of scratch
func toom3_eval[e1: i64, em1: i64, em2: i64, ap: i64, k: i64, s: i64, w: i64] return[i64] {
    expr a1 = ap +% k *% 8;
    expr a2 = ap +% 2 *% k *% 8;
    // g = a0 + a2 in e1
    mpn_copyi[e1, ap, k];
    expr cg = mpn_add_n[e1, e1, a2, s];
    mp_put[e1, k, mpn_add_1[e1 +% s *% 8, e1 +% s *% 8, k -% s, cg]];
    expr sm1 = mpn_absdiff[em1, e1, k +% 1, a1, k];
    // a(1) = g + a1
    expr c1 = mpn_add_n[e1, e1, a1, k];
    mp_put[e1, k, mp_get[e1, k] +% c1];
    // a(-2) = (a0 + 4 a2) - 2 a1
    mpn_zero[w, k +% 1];
    mpn_copyi[w, a2, s];
    mp_put[w, s, mpn_lshift[w, w, s, 2]];
    expr c4 = mpn_add_n[w, w, ap, k];
    mp_put[w, k, mp_get[w, k] +% c4];
    mp_put[em2, k, mpn_lshift[em2, a1, k, 1]];
    expr sm2 = mpn_absdiff[em2, w, k +% 1, em2, k +% 1];
    return sm1 +% 2 *% sm2;
}

// rp[2n] = ap[n] * bp[n] by Toom-3 at 0, 1, -1, -2 and infinity, with
// Bodrato's interpolation; signed intermediates are W-limb two's complement.
// tp is scratch of mpn_mul_itch[n, n] limbs.
export func mpn_toom3_n[rp: i64, ap: i64, bp: i64, n: i64, tp: i64] {
    expr k   = (n +% 2) / 3;
    expr s   = n -% 2 *% k;
    expr k1  = k +% 1;
    expr w   = 2 *% k +% 4;
    expr a1  = tp;
    expr am1 = a1 +% k1 *% 8;
    expr am2 = am1 +% k1 *% 8;
    expr b1  = am2 +% k1 *% 8;
    expr bm1 = b1 +% k1 *% 8;
    expr bm2 = bm1 +% k1 *% 8;
    expr ws  = bm2 +% k1 *% 8;
    expr v1  = ws +% k1 *% 8;
    expr vm1 = v1 +% w *% 8;
    expr vm2 = vm1 +% w *% 8;
    expr v0  = vm2 +% w *% 8;
    expr vi  = v0 +% w *% 8;
    expr rec = vi +% w *% 8;
    expr sa  = toom3_eval[a1, am1, am2, ap, k, s, ws];
    expr sb  = toom3_eval[b1, bm1, bm2, bp, k, s, ws];
    mpn_zero[v1, 5 *% w];
    mpn_mul_n[v1, a1, b1, k1, rec];
    mpn_mul_n[vm1, am1, bm1, k1, rec];
    if[((sa ^^ sb) & 1) != 0] {
        mpn_neg[vm1, vm1, w];
    };
    mpn_mul_n[vm2, am2, bm2, k1, rec];
    if[((sa ^^ sb) & 2) != 0] {
        mpn_neg[vm2, vm2, w];
    };
    mpn_mul_n[v0, ap, bp, k, rec];
    mpn_mul_n[vi, ap +% 2 *% k *% 8, bp +% 2 *% k *% 8, s, rec];
    // r3 = (v(-2) - v(1)) / 3
    mpn_sub_n[vm2, vm2, v1, w];
    mpn_divexact_by3[vm2, w];
    // r1 = (v(1) - v(-1)) / 2
    mpn_sub_n[v1, v1, vm1, w];
    mpn_rshift1_signed[v1, w];
    // r2 = v(-1) - v(0)
    mpn_sub_n[vm1, vm1, v0, w];
    // r3 = (r2 - r3) / 2 + 2 v(inf)
    mpn_sub_n[vm2, vm1, vm2, w];
    mpn_rshift1_signed[vm2, w];
    mpn_add_n[vm2, vm2, vi, w];
    mpn_add_n[vm2, vm2, vi, w];
    // r2 = r2 + r1 - v(inf)
    mpn_add_n[vm1, vm1, v1, w];
    mpn_sub_n[vm1, vm1, vi, w];
    // r1 = r1 - r3
    mpn_sub_n[v1, v1, vm2, w];
    // rp = v0 + r1 x + r2 x^2 + r3 x^3 + v(inf) x^4
    expr rn = 2 *% n;
    mpn_zero[rp, rn];
    mpn_copyi[rp, v0, 2 *% k];
    mpn_add_at[rp, rn, k, v1, w];
    mpn_add_at[rp, rn, 2 *% k, vm1, w];
    mpn_add_at[rp, rn, 3 *% k, vm2, w];
    mpn_add_at[rp, rn, 4 *% k, vi, 2 *% s];
}

// rp[2n] = ap[n] * bp[n]: schoolbook, Karatsuba or Toom-3 by size
export func mpn_mul_n[rp: i64, ap: i64, bp: i64, n: i64, tp: i64] {
    if[n < MP_KARA_T] {
        mpn_mul_basecase[rp, ap, n, bp, n];
    } elif[n < MP_TOOM3_T] {
        mpn_kara_n[rp, ap, bp, n, tp];
    } else {
        mpn_toom3_n[rp, ap, bp, n, tp];
    };
}

// rp[an + bn] = ap * bp, an >= bn >= 1, rp overlaps neither; tp is
// scratch of mpn_mul_itch[an, bn] limbs. Below MP_KARA_T schoolbook;
// balanced operands Karatsuba; a long a in bn-limb chunks.
export func mpn_mul[rp: i64, ap: i64, an: i64, bp: i64, bn: i64, tp: i64] {
    if[bn < MP_KARA_T] {
        mpn_mul_basecase[rp, ap, an, bp, bn];
        return;
    };
    if[an == bn] {
        mpn_mul_n[rp, ap, bp, bn, tp];
        return;
    };
    // first chunk straight into rp, then add the rest at their offsets
    mpn_mul_n[rp, ap, bp, bn, tp];
    mpn_zero[rp +% 2 *% bn *% 8, an -% bn];
    expr pr      = tp;
    expr rec     = tp +% 2 *% bn *% 8;
    mut off: i64 = bn;
    limit[off < an] {
        mut c: i64 = an -% off;
        if[c > bn] {
            set c = bn;
        };
        if[c == bn] {
            mpn_mul_n[pr, ap +% off *% 8, bp, bn, rec];
        } else {
            mpn_mul[pr, bp, bn, ap +% off *% 8, c, rec];
        };
        expr cy = mpn_add_n[rp +% off *% 8, rp +% off *% 8, pr, bn +% c];
        mpn_add_1[rp +% (off +% bn +% c) *% 8, rp +% (off +% bn +% c) *% 8, an -% off -% c, cy];
        set off +%= c;
    };
}

// ─── shifts and bitwise ─────────────────────────────────────────────────

// rp = ap << cnt over n limbs, 1 <= cnt <= 63 (in place, rp >= ap), the bits out
export func mpn_lshift[rp: i64, ap: i64, n: i64, cnt: i64] return[u64] {
    expr c     = cnt as u64;
    expr tc    = (64 -% cnt) as u64;
    mut hi     = mp_get[ap, n -% 1];
    expr out   = hi >> tc;
    mut i: i64 = n -% 1;
    limit[i > 0][i -%= 1] {
        expr lo = mp_get[ap, i -% 1];
        mp_put[rp, i, (hi << c) | (lo >> tc)];
        set hi = lo;
    };
    mp_put[rp, 0, hi << c];
    return out;
}

// rp = ap >> cnt over n limbs, 1 <= cnt <= 63 (in place, rp <= ap), the bits out (at the top of the limb)
export func mpn_rshift[rp: i64, ap: i64, n: i64, cnt: i64] return[u64] {
    expr c     = cnt as u64;
    expr tc    = (64 -% cnt) as u64;
    mut lo     = mp_get[ap, 0];
    expr out   = lo << tc;
    mut i: i64 = 0;
    limit[i < n -% 1][i +%= 1] {
        expr hi = mp_get[ap, i +% 1];
        mp_put[rp, i, (lo >> c) | (hi << tc)];
        set lo = hi;
    };
    mp_put[rp, n -% 1, lo >> c];
    return out;
}

export func mpn_and_n[rp: i64, ap: i64, bp: i64, n: i64] {
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        mp_put[rp, i, mp_get[ap, i] & mp_get[bp, i]];
    };
}

export func mpn_ior_n[rp: i64, ap: i64, bp: i64, n: i64] {
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        mp_put[rp, i, mp_get[ap, i] | mp_get[bp, i]];
    };
}

export func mpn_xor_n[rp: i64, ap: i64, bp: i64, n: i64] {
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        mp_put[rp, i, mp_get[ap, i] ^^ mp_get[bp, i]];
    };
}

// ─── divide ─────────────────────────────────────────────────────────────

export func mpn_com[rp: i64, ap: i64, n: i64] {
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        mp_put[rp, i, ~mp_get[ap, i]];
    };
}

// qp = ap / d over n limbs (in place), d != 0; the remainder out
export func mpn_divrem_1[qp: i64, ap: i64, n: i64, d: u64] return[u64] {
    expr s     = mp_clz[d];
    expr dn    = d << (s as u64);
    mut r: u64 = 0;
    if[s == 0] {
        mut i: i64 = n -% 1;
        limit[i >= 0][i -%= 1] {
            expr a = mp_get[ap, i];
            // r < d always; the top limb may be >= d, so r:a with r = 0 is fine
            mp_put[qp, i, mp_udiv_qrnnd[r, a, dn]];
            set r = G_mp_rem;
        };
        return r;
    };
    expr c     = s as u64;
    expr tc    = (64 -% s) as u64;
    mut hi     = mp_get[ap, n -% 1];
    set r      = hi >> tc;
    mut i: i64 = n -% 1;
    limit[i >= 0][i -%= 1] {
        mut lo: u64 = 0;
        if[i > 0] {
            set lo = mp_get[ap, i -% 1];
        };
        expr u0 = (hi << c) | (lo >> tc);
        mp_put[qp, i, mp_udiv_qrnnd[r, u0, dn]];
        set r  = G_mp_rem;
        set hi = lo;
    };
    return r >> c;
}

// limbs of scratch mpn_div_qr needs for nn, dn
// divisors and quotients of at least this many limbs divide by
// Burnikel-Ziegler
const MP_BZ_T: i64 = 60;

export func mpn_div_qr_itch[nn: i64, dn: i64] return[i64] {
    // the padded dividend, quotient blocks and divisor (~2nn + 10dn),
    // then about 12 n of Burnikel-Ziegler recursion for n <= 2dn
    return 2 *% nn +% 40 *% dn +% 16384;
}

// Knuth D: qp[nn - dn + 1] = np / dp, rp[dn] = np % dp, for nn >= dn >= 1
// and dp[dn - 1] != 0. tp is scratch of mpn_div_qr_itch limbs; qp and rp
// overlap nothing.
export func mpn_div_qr_knuth[qp: i64, rp: i64, np: i64, nn: i64, dp: i64, dn: i64, tp: i64] {
    if[dn == 1] {
        mp_put[rp, 0, mpn_divrem_1[qp, np, nn, mp_get[dp, 0]]];
        return;
    };
    expr s  = mp_clz[mp_get[dp, dn -% 1]];
    expr vn = tp;
    expr un = tp +% dn *% 8;
    if[s == 0] {
        mpn_copyi[vn, dp, dn];
        mpn_copyi[un, np, nn];
        mp_put[un, nn, 0];
    } else {
        mpn_lshift[vn, dp, dn, s];
        mp_put[un, nn, mpn_lshift[un, np, nn, s]];
    };
    expr v1    = mp_get[vn, dn -% 1];
    expr v2    = mp_get[vn, dn -% 2];
    mut j: i64 = nn -% dn;
    limit[j >= 0][j -%= 1] {
        expr u2       = mp_get[un, j +% dn];
        expr u1       = mp_get[un, j +% dn -% 1];
        expr u0       = mp_get[un, j +% dn -% 2];
        mut qhat: u64 = 0;
        mut rhat: u64 = 0;
        mut rovf: i64 = 0;
        if[u2 >= v1] {
            // u2 == v1 (u2 > v1 cannot happen): qhat = B - 1, rhat = u1 + v1
            set qhat = MP_MAX;
            set rhat = u1 +% v1;
            if[rhat < u1] {
                set rovf = 1;
            };
        } else {
            set qhat = mp_udiv_qrnnd[u2, u1, v1];
            set rhat = G_mp_rem;
        };
        // refine with the next divisor limb: while qhat * v2 > rhat:u0
        limit[rovf == 0] {
            expr ph = mp_umul_hi[qhat, v2];
            expr pl = qhat *% v2;
            if[ph < rhat || (ph == rhat && pl <= u0)] {
                break;
            };
            set qhat -%= 1;
            expr r2 = rhat +% v1;
            if[r2 < rhat] {
                set rovf = 1;
            };
            set rhat = r2;
        };
        expr up = un +% j *% 8;
        expr bw = mpn_submul_1[up, vn, dn, qhat];
        if[u2 < bw] {
            // qhat was one too large: add the divisor back
            set qhat -%= 1;
            expr cy = mpn_add_n[up, up, vn, dn];
            mp_put[un, j +% dn, u2 -% bw +% cy];
        } else {
            mp_put[un, j +% dn, u2 -% bw];
        };
        mp_put[qp, j, qhat];
    };
    if[s == 0] {
        mpn_copyi[rp, un, dn];
    } else {
        mpn_rshift[rp, un, dn, s];
        mp_put[rp, dn -% 1, mp_get[rp, dn -% 1] | (mp_get[un, dn] << ((64 -% s) as u64))];
    };
}

// ─── Burnikel-Ziegler ───────────────────────────────────────────────────

// qp[n], rp[n] = ap[2n] / bp[n] for a normalized bp (top bit set) and
// ap < bp B^n: halves by bz_3n2n while n is even and large, else Knuth D
func bz_2n1n[qp: i64, rp: i64, ap: i64, bp: i64, n: i64, tp: i64] {
    if[(n & 1) == 1 || n < MP_BZ_T] {
        // Knuth's quotient has n + 1 limbs, the top one zero here
        mpn_div_qr_knuth[tp, rp, ap, 2 *% n, bp, n, tp +% (n +% 1) *% 8];
        mpn_copyi[qp, tp, n];
        return;
    };
    expr h   = n / 2;
    expr r1  = tp;
    expr t3  = r1 +% n *% 8;
    expr rec = t3 +% 3 *% h *% 8;
    // the high half of q from the top 3h limbs, then the low half from
    // that remainder with the last h limbs of a below it
    bz_3n2n[qp +% h *% 8, r1, ap +% h *% 8, bp, h, rec];
    mpn_copyi[t3, ap, h];
    mpn_copyi[t3 +% h *% 8, r1, n];
    bz_3n2n[qp, rp, t3, bp, h, rec];
}

// qp[h], rp[2h] = ap[3h] / bp[2h] (normalized, ap < bp B^h): the quotient
// estimated from the top halves, corrected at most twice
func bz_3n2n[qp: i64, rp: i64, ap: i64, bp: i64, h: i64, tp: i64] {
    expr a1  = ap +% 2 *% h *% 8;
    expr b1  = bp +% h *% 8;
    expr r1  = tp;
    expr d   = r1 +% (h +% 1) *% 8;
    expr x   = d +% 2 *% h *% 8;
    expr rec = x +% (2 *% h +% 1) *% 8;
    if[mpn_cmp[a1, b1, h] < 0] {
        bz_2n1n[qp, r1, ap +% h *% 8, b1, h, rec];
        mp_put[r1, h, 0];
    } else {
        // a1 == b1: q = B^h - 1, and a1:a2 - q b1 = a2 + b1
        mut i: i64 = 0;
        limit[i < h][i +%= 1] {
            mp_put[qp, i, MP_MAX];
        };
        mp_put[r1, h, mpn_add_n[r1, ap +% h *% 8, b1, h]];
    };
    // x = r1 B^h + a3 - q b2, as 2h + 1 limbs of two's complement
    mpn_mul_n[d, qp, bp, h, rec];
    mpn_copyi[x, ap, h];
    mpn_copyi[x +% h *% 8, r1, h +% 1];
    expr bw = mpn_sub_n[x, x, d, 2 *% h];
    mp_put[x, 2 *% h, mp_get[x, 2 *% h] -% bw];
    limit[(mp_get[x, 2 *% h] >> 63) == 1] {
        mpn_sub_1[qp, qp, h, 1];
        expr cy = mpn_add_n[x, x, bp, 2 *% h];
        mp_put[x, 2 *% h, mp_get[x, 2 *% h] +% cy];
    };
    mpn_copyi[rp, x, 2 *% h];
}

/*
 * qp[nn - dn + 1] = np / dp, rp[dn] = np % dp, for nn >= dn >= 1 and
 * dp[dn - 1] != 0; tp is scratch of mpn_div_qr_itch limbs, qp and rp
 * overlap nothing. Knuth D, or Burnikel-Ziegler when the divisor and the
 * quotient are both large: the divisor padded with low zero limbs to a
 * block size m 2^k (m < MP_BZ_T) and normalized, the dividend divided a
 * block at a time from the top.
 */
export func mpn_div_qr[qp: i64, rp: i64, np: i64, nn: i64, dp: i64, dn: i64, tp: i64] {
    if[dn < MP_BZ_T || nn -% dn < MP_BZ_T] {
        mpn_div_qr_knuth[qp, rp, np, nn, dp, dn, tp];
        return;
    };
    mut m: i64 = dn;
    mut k: i64 = 0;
    limit[m >= MP_BZ_T] {
        set m = (m +% 1) / 2;
        set k +%= 1;
    };
    expr n   = m << k;
    expr pad = n -% dn;
    expr s   = mp_clz[mp_get[dp, dn -% 1]];
    expr len = nn +% pad +% 1;
    expr t   = (len +% n -% 1) / n;
    expr vn  = tp;
    expr un  = vn +% n *% 8;
    expr qq  = un +% t *% n *% 8;
    expr r   = qq +% (t -% 1) *% n *% 8;
    expr a   = r +% n *% 8;
    expr rec = a +% 2 *% n *% 8;
    mpn_zero[vn, n];
    mpn_zero[un, t *% n];
    if[s == 0] {
        mpn_copyi[vn +% pad *% 8, dp, dn];
        mpn_copyi[un +% pad *% 8, np, nn];
    } else {
        mpn_lshift[vn +% pad *% 8, dp, dn, s];
        mp_put[un, pad +% nn, mpn_lshift[un +% pad *% 8, np, nn, s]];
    };
    // the top block is below vn: its top limb is zero or the bits shifted out
    mpn_copyi[r, un +% (t -% 1) *% n *% 8, n];
    mut i: i64 = t -% 2;
    limit[i >= 0][i -%= 1] {
        mpn_copyi[a, un +% i *% n *% 8, n];
        mpn_copyi[a +% n *% 8, r, n];
        bz_2n1n[qq +% i *% n *% 8, r, a, vn, n, rec];
    };
    mpn_copyi[qp, qq, nn -% dn +% 1];
    if[s == 0] {
        mpn_copyi[rp, r +% pad *% 8, dn];
    } else {
        mpn_rshift[rp, r +% pad *% 8, dn, s];
        if[pad +% dn < n] {
            mp_put[rp, dn -% 1, mp_get[rp, dn -% 1] | (mp_get[r, pad +% dn] << ((64 -% s) as u64))];
        };
    };
}

// ─── decimal text (basecase) ────────────────────────────────────────────

const MP_TEN19: u64 = 10000000000000000000;

// decimal digits of ap[n] into buf (at least 20 * n + 1 bytes), most
// significant first, no sign; destroys ap. The length out.
export func mpn_get_str10[buf: i64, ap: i64, n: i64] return[i64] {
    @unsafe {
        mut k: i64 = mpn_normalized_size[ap, n];
        if[k == 0] {
            set deref[bitcast[buf, rawptr], u8] = 48;
            return 1;
        };
        // chunks of 19 digits, least significant first, written backward from the end
        expr cap    = 20 *% n;
        mut at: i64 = cap;
        limit[k > 0] {
            mut r: u64 = mpn_divrem_1[ap, ap, k, MP_TEN19];
            set k      = mpn_normalized_size[ap, k];
            mut d: i64 = 0;
            limit[d < 19 && (k > 0 || r != 0)][d +%= 1] {
                set at -%= 1;
                set deref[bitcast[buf +% at, rawptr], u8] = (48 +% (r % 10)) as u8;
                set r                                     = r / 10;
            };
        };
        expr len   = cap -% at;
        mut i: i64 = 0;
        limit[i < len][i +%= 1] {
            set deref[bitcast[buf +% i, rawptr], u8] = deref[bitcast[buf +% at +% i, rawptr], u8];
        };
        return len;
    };
}

// rp = the decimal digits at s[len] (ASCII '0'..'9' only); rp must hold
// len / 19 + 1 limbs. The limb count out (normalized).
export func mpn_set_str10[rp: i64, s: i64, len: i64] return[i64] {
    @unsafe {
        mut n: i64 = 0;
        mut i: i64 = 0;
        limit[i < len] {
            mut chunk: u64 = 0;
            mut mul: u64   = 1;
            mut d: i64     = 0;
            limit[d < 19 && i < len][d +%= 1] {
                set chunk = chunk *% 10 +% ((deref[bitcast[s +% i, rawptr], u8] as u64) -% 48);
                set mul   = mul *% 10;
                set i +%= 1;
            };
            expr cy = mpn_mul_1[rp, rp, n, mul];
            if[cy != 0] {
                mp_put[rp, n, cy];
                set n +%= 1;
            };
            expr c2 = mpn_add_1[rp, rp, n, chunk];
            if[c2 != 0] {
                mp_put[rp, n, c2];
                set n +%= 1;
            };
        };
        return mpn_normalized_size[rp, n];
    };
}
