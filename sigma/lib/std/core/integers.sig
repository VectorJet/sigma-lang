/*
 * std/core/integers — integer arithmetic beyond the operators (libsig core;
 * freestanding): overflow-aware, saturating and wrapping forms, bit
 * manipulation, and number-theoretic helpers.
 *
 * The language operators trap on overflow (R010); here overflow is a value
 * you can test (`add_overflows`), a typed error (`add_checked`), or defined
 * behaviour (`sat_*`, the language's `+%`/`*%`). i64 unless named u64.
 */

mode[functional];

use[std::core::errors];

// ---- overflow tests (no trap) ------------------------------------------------------------------

func add_overflows[a: i64, b: i64] return[bool] {
    expr r = a +% b;
    return ((a ^^ r) & (b ^^ r)) < 0;
}

func sub_overflows[a: i64, b: i64] return[bool] {
    expr r = a -% b;
    return ((a ^^ b) & (a ^^ r)) < 0;
}

func mul_overflows[a: i64, b: i64] return[bool] {
    // the high word is the low one's sign, and nothing else
    return mul_hi_signed[a, b] != (a *% b) >> 63;
}

// no i128 here: std's lowest modules import this one, on 32-bit targets too
private isolated func mul_hi_signed[a: i64, b: i64] return[i64] = @sigil {
    %x = arg a
    %y = arg b
    %r = smulh i64 %x, %y
    ret i64 %r
};

// ---- checked: the value or errors::CoreError.Overflow --------------------------------------------

func add_checked[a: i64, b: i64] return[i64!errors::CoreError] {
    if[add_overflows[a, b]] {
        return Err[errors::CoreError.Overflow];
    };
    return Ok[a + b];
}

func sub_checked[a: i64, b: i64] return[i64!errors::CoreError] {
    if[sub_overflows[a, b]] {
        return Err[errors::CoreError.Overflow];
    };
    return Ok[a - b];
}

func mul_checked[a: i64, b: i64] return[i64!errors::CoreError] {
    if[mul_overflows[a, b]] {
        return Err[errors::CoreError.Overflow];
    };
    return Ok[a * b];
}

// ---- saturating: clamp to i64's range -----------------------------------------------------------------

func sat_add[a: i64, b: i64] return[i64] {
    if[add_overflows[a, b]] {
        if[a < 0] {
            return 0 - 9223372036854775807 - 1;
        };
        return 9223372036854775807;
    };
    return a + b;
}

func sat_sub[a: i64, b: i64] return[i64] {
    if[sub_overflows[a, b]] {
        if[a < 0] {
            return 0 - 9223372036854775807 - 1;
        };
        return 9223372036854775807;
    };
    return a - b;
}

func sat_mul[a: i64, b: i64] return[i64] {
    if[mul_overflows[a, b]] {
        if[(a < 0) != (b < 0)] {
            return 0 - 9223372036854775807 - 1;
        };
        return 9223372036854775807;
    };
    return a * b;
}

// ---- sign, ordering ---------------------------------------------------------------------------------------

// min, max and clamp are generic over every num type: std::core::math

func sign[v: i64] return[i64] {
    if[v < 0] {
        return 0 - 1;
    };
    if[v > 0] {
        return 1;
    };
    return 0;
}

// |v| as an unsigned value, so i64's minimum is representable
func unsigned_abs[v: i64] return[u64] {
    if[v < 0] {
        return ((0 - (v + 1)) as u64) + 1;
    };
    return v as u64;
}

// |a - b| as an unsigned value, never overflowing
func abs_diff[a: i64, b: i64] return[u64] {
    @unsafe {
        // the wrapped difference has the right bits, read unsigned
        if[a >= b] {
            return bitcast[a -% b, u64];
        };
        return bitcast[b -% a, u64];
    };
}

// ---- division family -------------------------------------------------------------------------------------------

// rounding toward negative infinity (b != 0)
func div_floor[a: i64, b: i64] return[i64] {
    expr q = a / b;
    if[(a % b != 0) && ((a < 0) != (b < 0))] {
        return q - 1;
    };
    return q;
}

// the remainder with the divisor's sign (b != 0)
func mod_floor[a: i64, b: i64] return[i64] {
    expr r = a % b;
    if[r != 0 && ((r < 0) != (b < 0))] {
        return r + b;
    };
    return r;
}

// rounding toward positive infinity (b != 0)
func div_ceil[a: i64, b: i64] return[i64] {
    expr q = a / b;
    if[(a % b != 0) && ((a < 0) == (b < 0))] {
        return q + 1;
    };
    return q;
}

// ---- bits (u64) ------------------------------------------------------------------------------------------------------

func popcount[v: u64] return[i64] {
    mut n: i64 = 0;
    mut x      = v;
    limit[x != 0] {
        set x = x & (x - 1);
        set n += 1;
    };
    return n;
}

// trailing / leading zero bits; both 64 for zero (one instruction on arm64,
// a short branch-free sequence elsewhere: sigIL clz / ctz)
isolated func ctz[v: u64] return[i64] = @sigil {
    %x = arg v
    %r = ctz u64 %x
    %i = bitcast u64 %r to i64
    ret i64 %i
};

isolated func clz[v: u64] return[i64] = @sigil {
    %x = arg v
    %r = clz u64 %x
    %i = bitcast u64 %r to i64
    ret i64 %i
};

// number of bits needed to represent v (0 for 0)
func bit_length[v: u64] return[i64] {
    return 64 - clz[v];
}

func rotl[v: u64, n: i64] return[u64] {
    expr k = n & 63;
    if[k == 0] {
        return v;
    };
    return (v << (k as u64)) | (v >> ((64 - k) as u64));
}

func rotr[v: u64, n: i64] return[u64] {
    expr k = n & 63;
    if[k == 0] {
        return v;
    };
    return (v >> (k as u64)) | (v << ((64 - k) as u64));
}

func bswap64[v: u64] return[u64] {
    mut r: u64 = 0;
    mut x      = v;
    mut i: i64 = 0;
    limit[i < 8][i += 1] {
        set r = (r << 8) | (x & 255);
        set x = x >> 8;
    };
    return r;
}

func reverse_bits[v: u64] return[u64] {
    mut r: u64 = 0;
    mut x      = v;
    mut i: i64 = 0;
    limit[i < 64][i += 1] {
        set r = (r << 1) | (x & 1);
        set x = x >> 1;
    };
    return r;
}

// the high 64 bits of the 128-bit product
isolated func mul_hi[a: u64, b: u64] return[u64] = @sigil {
    %x = arg a
    %y = arg b
    %r = umulh u64 %x, %y
    ret u64 %r
};

// ---- number theory ------------------------------------------------------------------------------------------------------

func gcd[a: i64, b: i64] return[u64] {
    mut x = unsigned_abs[a];
    mut y = unsigned_abs[b];
    limit[y != 0] {
        expr t = x % y;
        set x  = y;
        set y  = t;
    };
    return x;
}

// radix^power, or an Overflow error; power >= 0
func pow_checked[radix: i64, power: i64] return[i64!errors::CoreError] {
    if[power < 0] {
        return Err[errors::CoreError.InvalidArgument];
    };
    mut result: i64 = 1;
    mut i: i64      = 0;
    limit[i < power][i += 1] {
        if[mul_overflows[result, radix]] {
            return Err[errors::CoreError.Overflow];
        };
        set result = result * radix;
    };
    return Ok[result];
}

// floor(sqrt(v)) for v >= 0
func isqrt[v: i64] return[i64] {
    if[v < 2] {
        return v;
    };
    mut lo: i64 = 1;
    mut hi: i64 = 3037000499; // floor(sqrt(2^63 - 1))
    if[hi > v] {
        set hi = v;
    };
    limit[lo < hi] {
        expr mid = lo + (hi - lo + 1) / 2;
        if[mid <= v / mid] {
            set lo = mid;
        } else {
            set hi = mid - 1;
        };
    };
    return lo;
}

// floor(log10 v) for v > 0; -1 otherwise
func log10_floor[v: i64] return[i64] {
    if[v <= 0] {
        return 0 - 1;
    };
    mut n: i64 = 0;
    mut x      = v;
    limit[x >= 10] {
        set x = x / 10;
        set n += 1;
    };
    return n;
}
