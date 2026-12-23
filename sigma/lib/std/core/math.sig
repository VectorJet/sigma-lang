/*
 * std/core/math — floating point (libsig core; freestanding): IEEE-754
 * primitives (classification, sign and bit access, rounding, comparison) and
 * the elementary functions.
 * The first half is exact (bit patterns, rounding, comparison); the second
 * half is the elementary functions (sqrt, exp, log, sin, cos, tan, pow),
 * evaluated by Newton's method and short series: sqrt starts from a bit-level
 * guess; exp and log reduce to a small interval (x = k ln2 + r, x = m 2^e);
 * sin and cos reduce by quarter periods (pi/2 in three parts) and evaluate
 * their Taylor polynomials; pow squares for integer exponents and uses
 * exp(y log x) otherwise. Results are within a few ulps over ordinary ranges.
 *
 * NaN and infinity are built from their bit patterns; there is no literal.
 */

mode[functional];

const PI: f64           = 3.141592653589793;
const TAU: f64          = 6.283185307179586;
const E: f64            = 2.718281828459045;
const EPSILON: f64      = 2.220446049250313e-16; // 2^-52, ulp of 1.0
const MAX: f64          = 1.7976931348623157e308;
const MIN_POSITIVE: f64 = 2.2250738585072014e-308;

func to_bits[x: f64] return[i64] {
    @unsafe {
        return bitcast[x, i64];
    };
}

func from_bits[b: i64] return[f64] {
    @unsafe {
        return bitcast[b, f64];
    };
}

func inf[] return[f64] {
    return from_bits[2047 << 52];
}

func nan[] return[f64] {
    return from_bits[(2047 << 52) | (1 << 51)];
}

// ---- classification ------------------------------------------------------------------------

func is_nan[x: f64] return[bool] {
    return x != x;
}

func is_inf[x: f64] return[bool] {
    return (to_bits[x] & 9223372036854775807) == (2047 << 52);
}

func is_finite[x: f64] return[bool] {
    return ((to_bits[x] >> 52) & 2047) != 2047;
}

// true for -0.0 and negative values (and negative NaNs)
func signbit[x: f64] return[bool] {
    return to_bits[x] < 0;
}

// ---- sign ----------------------------------------------------------------------------------------

func abs[x: f64] return[f64] {
    return from_bits[to_bits[x] & 9223372036854775807];
}

func copysign[mag: f64, sgn: f64] return[f64] {
    return from_bits[(to_bits[mag] & 9223372036854775807) | (to_bits[sgn] & (0 - 9223372036854775807 - 1))];
}

// -1.0, 0.0, 1.0 (NaN stays NaN)
func sign[x: f64] return[f64] {
    if[x > 0.0] {
        return 1.0;
    };
    if[x < 0.0] {
        return 0.0 - 1.0;
    };
    return x;
}

// ---- rounding ------------------------------------------------------------------------------------------
// Above 2^52 every f64 is already an integer, so those (and NaN, inf) pass through.

func integral_already[x: f64] return[bool] {
    return x != x || x >= 4503599627370496.0 || x <= 0.0 - 4503599627370496.0;
}

// toward zero
func trunc[x: f64] return[f64] {
    if[x != x || x >= 4503599627370496.0 || x <= 0.0 - 4503599627370496.0] {
        return x;
    };
    return (x as[truncate, i64]) as f64;
}

func floor[x: f64] return[f64] {
    if[x != x || x >= 4503599627370496.0 || x <= 0.0 - 4503599627370496.0] {
        return x;
    };
    expr t = (x as[truncate, i64]) as f64;
    if[t > x] {
        return t - 1.0;
    };
    return t;
}

func ceil[x: f64] return[f64] {
    if[integral_already[x]] {
        return x;
    };
    expr t = trunc[x];
    if[t < x] {
        return t + 1.0;
    };
    return t;
}

// to nearest, halves away from zero
func round[x: f64] return[f64] {
    if[integral_already[x]] {
        return x;
    };
    expr t = trunc[x];
    expr d = x - t; // exact
    if[d >= 0.5] {
        return t + 1.0;
    };
    if[d <= 0.0 - 0.5] {
        return t - 1.0;
    };
    return t;
}

// the fractional part, x - trunc(x)
func fract[x: f64] return[f64] {
    return x - trunc[x];
}

// x - y * trunc(x / y): C's fmod for moderate quotients (|x / y| < 2^52)
func rem[x: f64, y: f64] return[f64] {
    return x - y * trunc[x / y];
}

// ---- comparison and interpolation ---------------------------------------------------------------------------

// min, max and clamp, for f64 and every other num type: std::core::order

func lerp[a: f64, b: f64, t: f64] return[f64] {
    return a + (b - a) * t;
}

// |a - b| <= tol
func approx_eq[a: f64, b: f64, tol: f64] return[bool] {
    return abs[a - b] <= tol;
}

// ---- conversion ----------------------------------------------------------------------------------------------------

// to i64, clamped to its range; NaN is 0
func to_i64_saturating[x: f64] return[i64] {
    if[x != x] {
        return 0;
    };
    if[x >= 9223372036854775807.0] {
        return 9223372036854775807;
    };
    if[x <= 0.0 - 9223372036854775808.0] {
        return 0 - 9223372036854775807 - 1;
    };
    return x as[truncate, i64];
}

// ---- elementary functions ------------------------------------------------------------------------------

// |x| by comparison (safe; abs above reads the sign bit and is unsafe)
func fabs[x: f64] return[f64] {
    if[x < 0.0] {
        return 0.0 - x;
    };
    return x;
}

const LN2: f64    = 0.6931471805599453;
const LN2_HI: f64 = 0.6931471803691238;
const LN2_LO: f64 = 0.00000000019082149292705877;
const PIO2_1: f64 = 1.5707963267341256;
const PIO2_2: f64 = 0.00000000006077100506506192;
const PIO2_3: f64 = 0.00000000000000000002022266248795950732;

// x * 2^k for a small k
func scale2[x: f64, k: i64] return[f64] {
    if[k >= 0 - 1000 && k <= 1000] {
        return x * from_bits[(k + 1023) << 52];
    };
    mut r = x;
    mut n = k;
    limit[n > 1000][n -= 1000] {
        set r = r * from_bits[(1000 + 1023) << 52];
    };
    limit[n < 0 - 1000][n += 1000] {
        set r = r * from_bits[(1023 - 1000) << 52];
    };
    return r * from_bits[(n + 1023) << 52];
}

// sqrt: the hardware instruction (correctly rounded, NaN for x < 0) where
// the target has one; arm32 (the GBA, no FPU) keeps Newton's method
isolated func sqrt[x: f64] return[f64] = @sigil x86_64 {
    %x = arg x
    %r = sqrt f64 %x
    ret f64 %r
};

isolated func sqrt[x: f64] return[f64] = @sigil aarch64 {
    %x = arg x
    %r = sqrt f64 %x
    ret f64 %r
};

isolated func sqrt[x: f64] return[f64] = @sigil riscv64 {
    %x = arg x
    %r = sqrt f64 %x
    ret f64 %r
};

isolated func sqrt[x: f64] return[f64] {
    if[x <= 0.0 || x != x] {
        if[x == 0.0] {
            return x;
        };
        return 0.0 / 0.0;
    };
    // halve the exponent for a first guess, then Newton
    mut y = from_bits[(to_bits[x] >> 1) + 2305843009213693952];
    over[i = 1 to 6] {
        set y = 0.5 * (y + x / y);
    };
    return y;
}

// 0.5 with the sign of x (adding it before truncating rounds to nearest)
func if_half[x: f64] return[f64] {
    if[x >= 0.0] {
        return 0.5;
    };
    return 0.0 - 0.5;
}

func exp[x: f64] return[f64] {
    if[x != x] {
        return x;
    };
    if[x > 709.8] {
        return 1.0 / 0.0;
    };
    if[x < 0.0 - 745.2] {
        return 0.0;
    };
    // x = k ln2 + r, |r| <= ln2 / 2
    expr kq  = x / LN2;
    expr k   = (kq + (if_half[kq])) as[truncate, i64];
    expr kf  = k as f64;
    expr r   = (x - kf * LN2_HI) - kf * LN2_LO;
    expr sum = 1.0 + r * (1.0 + r * (0.5 + r * (0.16666666666666666 + r * (0.041666666666666664 + r * (0.008333333333333333 + r * (0.001388888888888889 + r * (0.0001984126984126984 + r * (2.48015873015873e-05 + r * (2.7557319223985893e-06 + r * (2.755731922398589e-07 + r * (2.505210838544172e-08 + r * (2.08767569878681e-09 + r * (1.6059043836821613e-10)))))))))))));
    return scale2[sum, k];
}

func log[x: f64] return[f64] {
    if[x != x || x < 0.0] {
        return 0.0 / 0.0;
    };
    if[x == 0.0] {
        return 0.0 - 1.0 / 0.0;
    };
    if[x == 1.0 / 0.0] {
        return x;
    };
    // x = m 2^e with m in [sqrt(1/2), sqrt(2))
    mut b      = to_bits[x];
    mut e: i64 = ((b >> 52) & 2047) - 1023;
    if[((b >> 52) & 2047) == 0] {
        // subnormal: scale up first
        set b = to_bits[x * 18014398509481984.0];
        set e = ((b >> 52) & 2047) - 1023 - 54;
    };
    mut m = from_bits[(b & 4503599627370495) | 4607182418800017408];
    if[m > 1.4142135623730951] {
        set m = m / 2.0;
        set e += 1;
    };
    // log m = 2 atanh s, s = (m - 1) / (m + 1)
    expr s   = (m - 1.0) / (m + 1.0);
    expr s2  = s * s;
    mut term = s;
    mut sum  = 0.0;
    over[n = 0 to 30] {
        set sum += term / ((2 * n + 1) as f64);
        set term = term * s2;
    };
    expr ef = e as f64;
    return ef * LN2_HI + (2.0 * sum + ef * LN2_LO);
}

func sin[x: f64] return[f64] {
    return sincos[x, 0];
}

func cos[x: f64] return[f64] {
    return sincos[x, 1];
}

func tan[x: f64] return[f64] {
    return sin[x] / cos[x];
}

// sin (which 0) or cos (which 1) by quarter-period reduction
func sincos[x: f64, which: i64] return[f64] {
    if[x != x || x == 1.0 / 0.0 || x == 0.0 - 1.0 / 0.0] {
        return 0.0 / 0.0;
    };
    mut q = x / PIO2_1;
    if[q >= 0.0] {
        set q = floor[q + 0.5];
    } else {
        set q = 0.0 - floor[0.5 - q];
    };
    expr r       = ((x - q * PIO2_1) - q * PIO2_2) - q * PIO2_3;
    mut quadrant = (q as[truncate, i64]) % 4;
    if[quadrant < 0] {
        set quadrant += 4;
    };
    set quadrant = (quadrant + which) % 4;
    expr r2      = r * r;
    // sin r and cos r by their Taylor polynomials (|r| <= pi/4), Horner form
    if[quadrant == 0 || quadrant == 2] {
        expr ss = r * (1.0 - r2 * (0.16666666666666666 - r2 * (0.008333333333333333 - r2 * (0.0001984126984126984 - r2 * (2.7557319223985893e-06 - r2 * (2.505210838544172e-08 - r2 * (1.6059043836821613e-10 - r2 * (7.647163731819816e-13))))))));
        if[quadrant == 0] { return ss; };
        return 0.0 - ss;
    };
    expr cs = 1.0 - r2 * (0.5 - r2 * (0.041666666666666664 - r2 * (0.001388888888888889 - r2 * (2.48015873015873e-05 - r2 * (2.755731922398589e-07 - r2 * (2.08767569878681e-09 - r2 * (1.1470745597729725e-11 - r2 * (4.779477332387385e-14 - r2 * (1.5619206968586225e-16)))))))));
    if[quadrant == 1] { return cs; };
    return 0.0 - cs;
}

func pow[radix: f64, power: f64] return[f64] {
    if[power == 0.0] {
        return 1.0;
    };
    expr ei = power as[truncate, i64];
    if[(ei as f64) == power && ei < 1073741824 && ei > 0 - 1073741824] {
        // an integer power: square and multiply
        mut n = ei;
        if[n < 0] {
            set n = 0 - n;
        };
        mut acc = 1.0;
        mut b   = radix;
        limit[n > 0] {
            if[(n & 1) == 1] {
                set acc = acc * b;
            };
            set b = b * b;
            set n = n >> 1;
        };
        if[ei < 0] {
            return 1.0 / acc;
        };
        return acc;
    };
    if[radix < 0.0] {
        return 0.0 / 0.0;
    };
    if[radix == 0.0 && power > 0.0] {
        return 0.0;
    };
    if[radix == 0.0] {
        return 1.0 / 0.0;
    };
    return exp[power * log[radix]];
}
