/*
 * std/num/bigint — arbitrary-precision signed integers with Python's
 * semantics: floor division and modulo (div_floor, mod_floor; div_trunc for
 * C's), shifts as floor (shr of a negative rounds down), and the bitwise
 * operations on two's complement of unbounded width (and_, or_, xor_, not_).
 *
 *   use[std::num::bigint];
 *   expr a = bigint::from_str["-123456789012345678901234567890"]?;
 *   expr b = bigint::shl[bigint::from_i64[1], 600];
 *   expr c = bigint::mul[a, b];
 *   io::print[bigint::to_str[c]?[..], "\n"];
 *
 * A value is a sign and a magnitude in base 2^16 limbs, least significant
 * first, with no high zero limbs (zero: no limbs, not negative). Every
 * operation returns a new value; values share nothing, and a program that
 * cares frees them with deinit[].
 */
mode[functional];

use[std::alloc::heap];
use[std::core::strings];
use[std::collections::text];
use[std::collections::vector];

const BASE: i64 = 65536;
const MASK: i64 = 65535;

store big {
    mut neg: bool;
    mut mag: vector::vector[i64];

    op deinit[self: big] {
        self.mag.deinit[];
    }

    op is_zero[self: big] return[bool] {
        return self.mag.count[] == 0;
    }

    op is_neg[self: big] return[bool] {
        return self.neg;
    }
}

store[enum] BigError {
    Syntax,
}

func limbs[] return[vector::vector[i64]] {
    return vector::vector_new[i64][heap::default_allocator[]];
}

// drop high zero limbs; zero is never negative
func norm[b: big] return[big] {
    limit[b.mag.count[] > 0 && b.mag.last[] == 0] {
        b.mag.pop[];
    };
    if[b.mag.count[] == 0] {
        set b.neg = false;
    };
    return b;
}

func zero[] return[big] {
    return big[neg = false, mag = limbs[]];
}

func from_i64[v: i64] return[big] {
    mut b = zero[];
    if[v < 0] {
        set b.neg = true;
    };
    // |v| without overflowing at the most negative value: limb by limb
    mut x = v;
    limit[x != 0] {
        mut l = x % BASE;
        if[l < 0] {
            set l = 0 - l;
        };
        b.mag.push[l];
        set x = x / BASE;
    };
    return norm[b];
}

func copy[a: big] return[big] {
    mut b     = zero[];
    set b.neg = a.neg;
    over[i = 0 until a.mag.count[]] {
        b.mag.push[a.mag.get[i]];
    };
    return b;
}

// limb i of a's magnitude, 0 past its end
func limb[a: big, i: i64] return[i64] {
    if[i < a.mag.count[]] {
        return a.mag.get[i];
    };
    return 0;
}

// ---- magnitudes ---------------------------------------------------------------

func mag_cmp[a: big, b: big] return[i64] {
    if[a.mag.count[] != b.mag.count[]] {
        if[a.mag.count[] < b.mag.count[]] {
            return 0 - 1;
        };
        return 1;
    };
    mut i = a.mag.count[] - 1;
    limit[i >= 0][i -= 1] {
        expr x = a.mag.get[i];
        expr y = b.mag.get[i];
        if[x != y] {
            if[x < y] {
                return 0 - 1;
            };
            return 1;
        };
    };
    return 0;
}

func mag_add[a: big, b: big] return[big] {
    mut r     = zero[];
    mut carry = 0;
    mut n     = a.mag.count[];
    if[b.mag.count[] > n] {
        set n = b.mag.count[];
    };
    over[i = 0 until n] {
        expr t = limb[a, i] + limb[b, i] + carry;
        r.mag.push[t & MASK];
        set carry = t >> 16;
    };
    if[carry != 0] {
        r.mag.push[carry];
    };
    return norm[r];
}

// |a| - |b| for |a| >= |b|
func mag_sub[a: big, b: big] return[big] {
    mut r      = zero[];
    mut borrow = 0;
    over[i = 0 until a.mag.count[]] {
        mut t      = a.mag.get[i] - limb[b, i] - borrow;
        set borrow = 0;
        if[t < 0] {
            set t += BASE;
            set borrow = 1;
        };
        r.mag.push[t];
    };
    return norm[r];
}

// ---- arithmetic ---------------------------------------------------------------

func neg[a: big] return[big] {
    mut r = copy[a];
    if[!r.is_zero[]] {
        set r.neg = !a.neg;
    };
    return r;
}

func abs[a: big] return[big] {
    mut r     = copy[a];
    set r.neg = false;
    return r;
}

func add[a: big, b: big] return[big] {
    if[a.neg == b.neg] {
        mut r = mag_add[a, b];
        if[!r.is_zero[]] {
            set r.neg = a.neg;
        };
        return r;
    };
    expr c = mag_cmp[a, b];
    if[c == 0] {
        return zero[];
    };
    if[c > 0] {
        mut r     = mag_sub[a, b];
        set r.neg = a.neg;
        return norm[r];
    };
    mut r     = mag_sub[b, a];
    set r.neg = b.neg;
    return norm[r];
}

func sub[a: big, b: big] return[big] {
    expr nb = neg[b];
    return add[a, nb];
}

func mul[a: big, b: big] return[big] {
    expr na = a.mag.count[];
    expr nb = b.mag.count[];
    mut r   = zero[];
    if[na == 0 || nb == 0] {
        return r;
    };
    over[i = 0 until na + nb] {
        r.mag.push[0];
    };
    over[i = 0 until na] {
        expr x    = a.mag.get[i];
        mut carry = 0;
        over[j = 0 until nb] {
            expr t = r.mag.get[i + j] + x * b.mag.get[j] + carry;
            r.mag.put[i + j, t & MASK];
            set carry = t >> 16;
        };
        mut k = i + nb;
        limit[carry != 0][k += 1] {
            expr t = r.mag.get[k] + carry;
            r.mag.put[k, t & MASK];
            set carry = t >> 16;
        };
    };
    set r.neg = a.neg != b.neg;
    return norm[r];
}

// -1, 0, 1
func cmp[a: big, b: big] return[i64] {
    if[a.neg != b.neg] {
        if[a.neg] {
            return 0 - 1;
        };
        return 1;
    };
    expr c = mag_cmp[a, b];
    if[a.neg] {
        return 0 - c;
    };
    return c;
}

func equal[a: big, b: big] return[bool] {
    return cmp[a, b] == 0;
}

// the number of bits of |a| (0 for zero)
func bit_length[a: big] return[i64] {
    expr n = a.mag.count[];
    if[n == 0] {
        return 0;
    };
    mut top = a.mag.get[n - 1];
    mut k   = 0;
    limit[top != 0][k += 1] {
        set top = top >> 1;
    };
    return (n - 1) * 16 + k;
}

// bit i of |a|
func mag_bit[a: big, i: i64] return[i64] {
    return (limb[a, i / 16] >> (i % 16)) & 1;
}

// |a| shifted left by k bits (sign kept)
func shl_mag[a: big, k: i64] return[big] {
    mut r     = zero[];
    set r.neg = a.neg;
    if[a.is_zero[]] {
        return r;
    };
    expr whole = k / 16;
    expr part  = k % 16;
    over[i = 0 until whole] {
        r.mag.push[0];
    };
    mut carry = 0;
    over[i = 0 until a.mag.count[]] {
        expr t = (a.mag.get[i] << part) | carry;
        r.mag.push[t & MASK];
        set carry = t >> 16;
    };
    if[carry != 0] {
        r.mag.push[carry];
    };
    return norm[r];
}

// |a| shifted right by k bits (sign kept; the bits shifted out are lost)
func shr_mag[a: big, k: i64] return[big] {
    mut r      = zero[];
    set r.neg  = a.neg;
    expr whole = k / 16;
    expr part  = k % 16;
    over[i = whole until a.mag.count[]] {
        expr lo = a.mag.get[i] >> part;
        expr hi = (limb[a, i + 1] << (16 - part)) & MASK;
        if[part == 0] {
            r.mag.push[a.mag.get[i]];
        } else {
            r.mag.push[lo | hi];
        };
    };
    return norm[r];
}

func shl[a: big, k: i64] return[big] {
    return shl_mag[a, k];
}

// floor(a / 2^k), as Python's >>
func shr[a: big, k: i64] return[big] {
    if[!a.neg] {
        return shr_mag[a, k];
    };
    // -(( |a| - 1 ) >> k) - 1
    expr one  = from_i64[1];
    expr m1   = mag_sub[a, one];
    expr q    = shr_mag[m1, k];
    mut r     = mag_add[q, one];
    set r.neg = true;
    return norm[r];
}

// (q, r) of |a| / |b| by shift and subtract; b != 0
store qr {
    mut q: big;
    mut r: big;
}

func mag_divmod[a: big, b: big] return[qr] {
    mut q      = zero[];
    mut rem    = zero[];
    expr nbits = bit_length[a];
    over[i = 0 until (nbits + 15) / 16] {
        q.mag.push[0];
    };
    mut ab = abs[b];
    mut i  = nbits - 1;
    limit[i >= 0][i -= 1] {
        // rem = rem * 2 + bit i
        set rem = shl_mag[rem, 1];
        if[mag_bit[a, i] == 1] {
            if[rem.mag.count[] == 0] {
                rem.mag.push[1];
            } else {
                rem.mag.put[0, rem.mag.get[0] | 1];
            };
        };
        if[mag_cmp[rem, ab] >= 0] {
            set rem = mag_sub[rem, ab];
            q.mag.put[i / 16, q.mag.get[i / 16] | (1 << (i % 16))];
        };
    };
    return qr[q = norm[q], r = norm[rem]];
}

// a / b rounded toward zero (C's), with the remainder's sign that of a
func divmod_trunc[a: big, b: big] return[qr!BigError] {
    if[b.is_zero[]] {
        return Err[BigError.Syntax];
    };
    mut d = mag_divmod[a, b];
    if[!d.q.is_zero[]] {
        set d.q.neg = a.neg != b.neg;
    };
    if[!d.r.is_zero[]] {
        set d.r.neg = a.neg;
    };
    return Ok[d];
}

func div_trunc[a: big, b: big] return[big!BigError] {
    expr d = divmod_trunc[a, b]?;
    return Ok[d.q];
}

// a // b and a % b, as Python has them (the remainder's sign that of b)
func divmod_floor[a: big, b: big] return[qr!BigError] {
    mut d = divmod_trunc[a, b]?;
    if[!d.r.is_zero[] && (d.r.neg != b.neg)] {
        set d.q = sub[d.q, from_i64[1]];
        set d.r = add[d.r, b];
    };
    return Ok[d];
}

func div_floor[a: big, b: big] return[big!BigError] {
    expr d = divmod_floor[a, b]?;
    return Ok[d.q];
}

func mod_floor[a: big, b: big] return[big!BigError] {
    expr d = divmod_floor[a, b]?;
    return Ok[d.r];
}

// ---- bitwise: two's complement of unbounded width ---------------------------

// a in two's complement over n limbs (n past a's magnitude: the sign extends)
func twos[a: big, n: i64] return[vector::vector[i64]] {
    mut v = limbs[];
    if[!a.neg] {
        over[i = 0 until n] {
            v.push[limb[a, i]];
        };
        return v;
    };
    // ~(|a| - 1)
    expr m1 = mag_sub[a, from_i64[1]];
    over[i = 0 until n] {
        v.push[(~limb[m1, i]) & MASK];
    };
    return v;
}

// the value of n two's complement limbs
func from_twos[v: vector::vector[i64]] return[big] {
    expr n = v.count[];
    mut r  = zero[];
    if[n > 0 && (v.get[n - 1] & 32768) != 0] {
        // negative: -(~v + 1)
        over[i = 0 until n] {
            r.mag.push[(~v.get[i]) & MASK];
        };
        set r     = norm[r];
        set r     = mag_add[r, from_i64[1]];
        set r.neg = true;
        return norm[r];
    };
    over[i = 0 until n] {
        r.mag.push[v.get[i]];
    };
    return norm[r];
}

func width_of[a: big, b: big] return[i64] {
    mut n = a.mag.count[];
    if[b.mag.count[] > n] {
        set n = b.mag.count[];
    };
    return n + 1;
}

// op: 0 and, 1 or, 2 xor
func bitwise[a: big, b: big, op_code: i64] return[big] {
    expr n = width_of[a, b];
    expr x = twos[a, n];
    expr y = twos[b, n];
    mut v  = limbs[];
    over[i = 0 until n] {
        if[op_code == 0] {
            v.push[x.get[i] & y.get[i]];
        } elif[op_code == 1] {
            v.push[x.get[i] | y.get[i]];
        } else {
            v.push[x.get[i] ^^ y.get[i]];
        };
    };
    return from_twos[v];
}

func and_[a: big, b: big] return[big] {
    return bitwise[a, b, 0];
}

func or_[a: big, b: big] return[big] {
    return bitwise[a, b, 1];
}

func xor_[a: big, b: big] return[big] {
    return bitwise[a, b, 2];
}

// ~a = -a - 1
func not_[a: big] return[big] {
    return sub[neg[a], from_i64[1]];
}

// 2^k
func pow2[k: i64] return[big] {
    return shl_mag[from_i64[1], k];
}

// 2^k - 1
func ones[k: i64] return[big] {
    return sub[pow2[k], from_i64[1]];
}

// ---- small values and text --------------------------------------------------

// does a fit in an i64? its value then (else 0)
func fits_i64[a: big] return[bool] {
    return bit_length[a] <= 62;
}

func to_i64[a: big] return[i64] {
    mut v = 0;
    mut i = a.mag.count[] - 1;
    limit[i >= 0][i -= 1] {
        set v = (v << 16) | a.mag.get[i];
    };
    if[a.neg] {
        return 0 - v;
    };
    return v;
}

// |a| / d and |a| % d for a small d (< 2^16), in place on a copy
func divmod_small[a: big, d: i64, rem_out: vector::vector[i64]] return[big] {
    mut q   = zero[];
    mut rem = 0;
    expr n  = a.mag.count[];
    over[i = 0 until n] {
        q.mag.push[0];
    };
    mut i = n - 1;
    limit[i >= 0][i -= 1] {
        expr cur = rem * BASE + a.mag.get[i];
        q.mag.put[i, cur / d];
        set rem = cur % d;
    };
    rem_out.put[0, rem];
    return norm[q];
}

// a in decimal
func to_str[a: big] return[own str!heap::AllocError] {
    if[a.is_zero[]] {
        return text::concat["0", ""];
    };
    // base-10000 digits, least significant first
    mut groups = limbs[];
    mut cur    = abs[a];
    mut rem    = limbs[];
    rem.push[0];
    limit[!cur.is_zero[]] {
        set cur = divmod_small[cur, 10000, rem];
        groups.push[rem.get[0]];
    };
    mut b = text::builder_new[heap::default_allocator[]];
    if[a.neg] {
        b.append["-"]?;
    };
    mut i       = groups.count[] - 1;
    expr digits = "0123456789";
    limit[i >= 0][i -= 1] {
        expr g = groups.get[i];
        // the first group without leading zeros, the rest as four digits
        mut started = i < groups.count[] - 1;
        mut p       = 1000;
        limit[p > 0][p /= 10] {
            expr dg = (g / p) % 10;
            if[dg != 0 || started || p == 1] {
                set started = true;
                b.append[digits[dg until dg + 1] as str]?;
            };
        };
    };
    return b.to_owned[];
}

// a decimal integer, with an optional leading '-'
func from_str[s: str] return[big!BigError] {
    mut i        = 0;
    expr n       = strings::len[s];
    mut negative = false;
    if[n > 0 && s[0] == 45] {
        set negative = true;
        set i        = 1;
    };
    if[i >= n] {
        return Err[BigError.Syntax];
    };
    mut r = zero[];
    // four digits at a time
    limit[i < n] {
        mut chunk = 0;
        mut scale = 1;
        mut k     = 0;
        limit[k < 4 && i < n][k += 1] {
            if[!strings::is_digit[s[i]]] {
                return Err[BigError.Syntax];
            };
            set chunk = chunk * 10 + ((s[i] as i64) - 48);
            set scale = scale * 10;
            set i += 1;
        };
        set r = add[mul[r, from_i64[scale]], from_i64[chunk]];
    };
    if[negative && !r.is_zero[]] {
        set r.neg = true;
    };
    return Ok[r];
}

// the value of words of 32 bits, least significant first (as Python's
// getrandbits assembles them)
func from_u32_words[w: vector::vector[i64]] return[big] {
    mut r = zero[];
    over[i = 0 until w.count[]] {
        r.mag.push[w.get[i] & MASK];
        r.mag.push[(w.get[i] >> 16) & MASK];
    };
    return norm[r];
}
