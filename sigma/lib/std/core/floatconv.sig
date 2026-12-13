/*
 * std/core/floatconv — exact conversion between decimal text and f64
 * (libsig core; freestanding).
 *
 *   floatconv::parse_f64["6.626e-34"]        correctly rounded (ties to even)
 *   floatconv::format_f64[buf[..], x]        shortest text that reads back as x
 *
 * Both directions go through a multi-precision decimal (800 digits) as in
 * Go's strconv (decimal.go, atof.go slow path, ftoa.go roundShortest; see
 * go/src/strconv), so results are exact for every input, including
 * subnormals and halfway cases. Short inputs take an exact f64 fast path.
 */

@build[opt = O2] // a leaf of numeric loops: fast even in -O0 programs (book 24.19)

mode[functional];

use[std::core::math];
use[std::core::strings];

const MAX_DIGITS: i64 = 800;
// largest shift the u64 arithmetic below allows
const MAX_SHIFT: i64 = 60;

// a decimal: 0.d[0]d[1]...d[nd-1] * 10^dp
store decimal {
    mut d:     array[u8, 800];
    mut nd:    i64;
    mut dp:    i64;
    mut trunc: bool;
}

func decimal_new[] return[decimal] {
    mut x = decimal[nd = 0, dp = 0, trunc = false];
    return x;
}

private func trim[a: decimal] {
    limit[a.nd > 0 && a.d[a.nd - 1] == 48] {
        set a.nd -= 1;
    };
    if[a.nd == 0] {
        set a.dp = 0;
    };
}

private func assign[a: decimal, v0: u64] {
    mut buf: array[u8, 24];
    mut n: i64 = 0;
    mut v      = v0;
    limit[v > 0] {
        set buf[n] = (48 + (v % 10)) as u8;
        set v      = v / 10;
        set n += 1;
    };
    set a.nd = 0;
    limit[n > 0] {
        set n -= 1;
        set a.d[a.nd] = buf[n];
        set a.nd += 1;
    };
    set a.dp    = a.nd;
    set a.trunc = false;
    trim[a];
}

// a * 2^-k, k <= MAX_SHIFT
private func right_shift[a: decimal, k: i64] {
    mut r: i64 = 0;
    mut w: i64 = 0;
    mut n: u64 = 0;
    expr ku    = k as u64;
    limit[(n >> ku) == 0][r += 1] {
        if[r >= a.nd] {
            if[n == 0] {
                set a.nd = 0;
                return;
            };
            limit[(n >> ku) == 0] {
                set n = n * 10;
                set r += 1;
            };
            break;
        };
        set n = n * 10 + ((a.d[r] - 48) as u64);
    };
    set a.dp -= r - 1;
    expr mask: u64 = ((1 as u64) << ku) - 1;
    limit[r < a.nd][r += 1] {
        expr c     = (a.d[r] - 48) as u64;
        expr dig   = n >> ku;
        set n      = n & mask;
        set a.d[w] = (dig + 48) as u8;
        set w += 1;
        set n = n * 10 + c;
    };
    limit[n > 0] {
        expr dig = n >> ku;
        set n    = n & mask;
        if[w < MAX_DIGITS] {
            set a.d[w] = (dig + 48) as u8;
            set w += 1;
        } else if[dig > 0] {
            set a.trunc = true;
        };
        set n = n * 10;
    };
    set a.nd = w;
    trim[a];
}

// a * 2^k, k <= MAX_SHIFT: the digits are produced least significant first
// into a scratch buffer, then copied back in order
private func left_shift[a: decimal, k: i64] {
    mut tmp: array[u8, 840];
    mut t: i64 = 0;
    mut n: u64 = 0;
    expr ku    = k as u64;
    mut r      = a.nd - 1;
    limit[r >= 0][r -= 1] {
        set n      = n + (((a.d[r] - 48) as u64) << ku);
        expr q     = n / 10;
        set tmp[t] = (48 + (n - q * 10)) as u8;
        set t += 1;
        set n = q;
    };
    limit[n > 0] {
        expr q     = n / 10;
        set tmp[t] = (48 + (n - q * 10)) as u8;
        set t += 1;
        set n = q;
    };
    set a.dp += t - a.nd;
    // tmp[t-1] is the most significant digit
    mut w: i64 = 0;
    limit[t > 0] {
        set t -= 1;
        if[w < MAX_DIGITS] {
            set a.d[w] = tmp[t];
            set w += 1;
        } else if[tmp[t] != 48] {
            set a.trunc = true;
        };
    };
    set a.nd = w;
    trim[a];
}

private func shift[a: decimal, k0: i64] {
    if[a.nd == 0] {
        return;
    };
    mut k = k0;
    if[k > 0] {
        limit[k > MAX_SHIFT][k -= MAX_SHIFT] {
            left_shift[a, MAX_SHIFT];
        };
        left_shift[a, k];
    } else if[k < 0] {
        limit[k < 0 - MAX_SHIFT][k += MAX_SHIFT] {
            right_shift[a, MAX_SHIFT];
        };
        right_shift[a, 0 - k];
    };
}

private func should_round_up[a: decimal, nd: i64] return[bool] {
    if[nd < 0 || nd >= a.nd] {
        return false;
    };
    if[a.d[nd] == 53 && nd + 1 == a.nd] {
        // exactly halfway: round to even, unless digits were dropped
        if[a.trunc] {
            return true;
        };
        return nd > 0 && ((a.d[nd - 1] - 48) % 2) == 1;
    };
    return a.d[nd] >= 53;
}

private func round_down[a: decimal, nd: i64] {
    if[nd < 0 || nd >= a.nd] {
        return;
    };
    set a.nd = nd;
    trim[a];
}

private func round_up[a: decimal, nd: i64] {
    if[nd < 0 || nd >= a.nd] {
        return;
    };
    mut i = nd - 1;
    limit[i >= 0][i -= 1] {
        if[a.d[i] < 57] {
            set a.d[i] += 1;
            set a.nd = i + 1;
            return;
        };
    };
    set a.d[0] = 49;
    set a.nd   = 1;
    set a.dp += 1;
}

private func round_at[a: decimal, nd: i64] {
    if[should_round_up[a, nd]] {
        round_up[a, nd];
    } else {
        round_down[a, nd];
    };
}

private func rounded_integer[a: decimal] return[u64] {
    if[a.dp > 20] {
        return 0xFFFFFFFFFFFFFFFF;
    };
    mut n: u64 = 0;
    mut i: i64 = 0;
    limit[i < a.dp && i < a.nd][i += 1] {
        set n = n * 10 + ((a.d[i] - 48) as u64);
    };
    limit[i < a.dp][i += 1] {
        set n = n * 10;
    };
    if[should_round_up[a, a.dp]] {
        set n += 1;
    };
    return n;
}

private func powtab[i: i64] return[i64] {
    if[i == 0] { return 1; };
    if[i == 1] { return 3; };
    if[i == 2] { return 6; };
    if[i == 3] { return 9; };
    if[i == 4] { return 13; };
    if[i == 5] { return 16; };
    if[i == 6] { return 19; };
    if[i == 7] { return 23; };
    if[i == 8] { return 26; };
    return 27;
}

// the f64 bits nearest to a (sign excluded)
private func float_bits[a: decimal] return[i64] {
    expr bias: i64     = 0 - 1023;
    expr inf_bits: i64 = 2047 << 52;
    if[a.nd == 0 || a.dp < 0 - 330] {
        return 0;
    };
    if[a.dp > 310] {
        return inf_bits;
    };
    mut ex: i64 = 0;
    limit[a.dp > 0] {
        expr n = powtab[a.dp];
        right_shift[a, n];
        set ex += n;
    };
    limit[a.dp < 0 || (a.dp == 0 && a.d[0] < 53)] {
        expr n = powtab[0 - a.dp];
        left_shift[a, n];
        set ex -= n;
    };
    // a is in [0.5, 1); the binary exponent for [1, 2)
    set ex -= 1;
    if[ex < bias + 1] {
        expr n = bias + 1 - ex;
        shift[a, 0 - n];
        set ex += n;
    };
    if[ex - bias >= 2047] {
        return inf_bits;
    };
    shift[a, 53];
    mut mant = rounded_integer[a];
    if[mant == ((2 as u64) << 52)] {
        set mant = mant >> 1;
        set ex += 1;
        if[ex - bias >= 2047] {
            return inf_bits;
        };
    };
    if[(mant & ((1 as u64) << 52)) == 0] {
        // subnormal
        set ex = bias;
    };
    return ((mant & (((1 as u64) << 52) - 1)) as i64) | (((ex - bias) & 2047) << 52);
}

// exact powers of ten representable in f64
private func exact_pow10[e: i64] return[f64] {
    mut r: f64 = 1.0;
    over[i = 0 until e] {
        set r = r * 10.0;
    };
    return r;
}

/*
 * Decimal text -> f64, correctly rounded: [+|-] digits [. digits] [(e|E)
 * [+|-] digits], also "inf", "infinity" and "nan" (any case). With
 * underscores, '_' between digits is skipped (the caller validates
 * placement). The whole string must be the number.
 */
func parse_f64_with[s: str, underscores: bool] return[f64!strings::ParseError] {
    expr n = s.len as i64;
    if[n == 0] {
        return Err[strings::ParseError.Empty];
    };
    mut i: i64 = 0;
    mut neg    = false;
    if[s[0] == 45 || s[0] == 43] {
        set neg = s[0] == 45;
        set i   = 1;
    };
    expr rest = s[i until s.len];
    if[strings::equal_fold[rest, "inf"] || strings::equal_fold[rest, "infinity"]] {
        if[neg] {
            return Ok[math::from_bits[(2047 << 52) | (1 << 63)]];
        };
        return Ok[math::from_bits[2047 << 52]];
    };
    if[strings::equal_fold[rest, "nan"]] {
        return Ok[math::from_bits[(2047 << 52) | (1 << 51)]];
    };
    mut a          = decimal_new[];
    mut saw_dot    = false;
    mut saw_digits = false;
    // the first 19 significant digits, for the fast path
    mut mant: u64    = 0;
    mut mdigits: i64 = 0;
    limit[i < n][i += 1] {
        expr c = s[i];
        if[c == 95 && underscores] {
            continue;
        };
        if[c == 46] {
            if[saw_dot] {
                break;
            };
            set saw_dot = true;
            set a.dp    = a.nd;
            continue;
        };
        if[c < 48 || c > 57] {
            break;
        };
        set saw_digits = true;
        if[c == 48 && a.nd == 0] {
            set a.dp -= 1;
            continue;
        };
        if[a.nd < MAX_DIGITS] {
            set a.d[a.nd] = c;
            set a.nd += 1;
            if[mdigits < 19] {
                set mant = mant * 10 + ((c - 48) as u64);
                set mdigits += 1;
            };
        } else if[c != 48] {
            set a.trunc = true;
        };
    };
    if[!saw_digits] {
        return Err[strings::ParseError.InvalidDigit];
    };
    if[!saw_dot] {
        set a.dp = a.nd;
    };
    if[i < n && (s[i] == 101 || s[i] == 69)] {
        set i += 1;
        if[i >= n] {
            return Err[strings::ParseError.InvalidDigit];
        };
        mut esign: i64 = 1;
        if[s[i] == 43 || s[i] == 45] {
            if[s[i] == 45] {
                set esign = 0 - 1;
            };
            set i += 1;
        };
        if[i >= n || s[i] < 48 || s[i] > 57] {
            return Err[strings::ParseError.InvalidDigit];
        };
        mut e: i64 = 0;
        limit[i < n && ((s[i] >= 48 && s[i] <= 57) || (s[i] == 95 && underscores))][i += 1] {
            if[s[i] != 95 && e < 10000] {
                set e = e * 10 + (s[i] - 48) as i64;
            };
        };
        set a.dp += e * esign;
    };
    if[i != n] {
        return Err[strings::ParseError.InvalidDigit];
    };
    mut bits: i64 = 0;
    // fast path: an exact integer mantissa and an exact power of ten
    expr e10 = a.dp - a.nd;
    if[!a.trunc && a.nd == mdigits && mant < ((1 as u64) << 53) && e10 >= 0 - 22 && e10 <= 22] {
        mut f = mant as f64;
        if[e10 >= 0] {
            set f = f * exact_pow10[e10];
        } else {
            set f = f / exact_pow10[0 - e10];
        };
        set bits = math::to_bits[f];
    } else {
        set bits = float_bits[a];
    };
    if[neg] {
        set bits = bits | (1 << 63);
    };
    return Ok[math::from_bits[bits]];
}

func parse_f64[s: str] return[f64!strings::ParseError] {
    return parse_f64_with[s, false];
}

// shortest digits of the f64 with mantissa mant and binary exponent ex
// (value = mant * 2^(ex - 52)) that still read back as it, into a
private func shortest[a: decimal, mant: u64, ex: i64] {
    assign[a, mant];
    shift[a, ex - 52];
    if[mant == 0] {
        set a.nd = 0;
        return;
    };
    expr minexp: i64 = 0 - 1022;
    if[ex > minexp && 332 * (a.dp - a.nd) >= 100 * (ex - 52)] {
        return;
    };
    mut upper = decimal_new[];
    assign[upper, mant * 2 + 1];
    shift[upper, ex - 52 - 1];
    mut mantlo: u64 = 0;
    mut explo: i64  = 0;
    if[mant > ((1 as u64) << 52) || ex == minexp] {
        set mantlo = mant - 1;
        set explo  = ex;
    } else {
        set mantlo = mant * 2 - 1;
        set explo  = ex - 1;
    };
    mut lower = decimal_new[];
    assign[lower, mantlo * 2 + 1];
    shift[lower, explo - 52 - 1];
    expr inclusive      = mant % 2 == 0;
    mut upperdelta: i64 = 0;
    mut ui: i64         = 0;
    limit[][ui += 1] {
        expr mi = ui - upper.dp + a.dp;
        if[mi >= a.nd] {
            break;
        };
        expr li   = ui - upper.dp + lower.dp;
        mut l: u8 = 48;
        if[li >= 0 && li < lower.nd] {
            set l = lower.d[li];
        };
        mut m: u8 = 48;
        if[mi >= 0] {
            set m = a.d[mi];
        };
        mut u: u8 = 48;
        if[ui < upper.nd] {
            set u = upper.d[ui];
        };
        expr okdown = l != m || (inclusive && li + 1 == lower.nd);
        if[upperdelta == 0 && m + 1 < u] {
            set upperdelta = 2;
        } else if[upperdelta == 0 && m != u] {
            set upperdelta = 1;
        } else if[upperdelta == 1 && (m != 57 || u != 48)] {
            set upperdelta = 2;
        };
        expr okup = upperdelta > 0 && (inclusive || upperdelta > 1 || ui + 1 < upper.nd);
        if[okdown && okup] {
            round_at[a, mi + 1];
            return;
        };
        if[okdown] {
            round_down[a, mi + 1];
            return;
        };
        if[okup] {
            round_up[a, mi + 1];
            return;
        };
    };
}

/*
 * f64 -> the shortest decimal text that parses back to exactly v, into buf
 * (at least 32 bytes): "nan", "inf", "-inf", plain notation ("0.001",
 * "1.5", "100.0") for decimal exponents in [-5, 21), else "1.5e+300".
 * Integral values keep a ".0" so they read back as floats. The byte count.
 */
func format_f64[buf: mut slice[u8], v: f64] return[i64] {
    expr bits  = math::to_bits[v];
    mut o: i64 = 0;
    mut bexp   = (bits >> 52) & 2047;
    mut mant   = (bits & ((1 << 52) - 1)) as u64;
    if[bexp == 2047] {
        if[mant != 0] {
            set buf[0] = 110; set buf[1] = 97; set buf[2] = 110;
            return 3;
        };
        if[bits < 0] {
            set buf[0] = 45;
            set o      = 1;
        };
        set buf[o] = 105; set buf[o + 1] = 110; set buf[o + 2] = 102;
        return o + 3;
    };
    if[bits < 0] {
        set buf[0] = 45;
        set o      = 1;
    };
    if[bexp == 0] {
        set bexp += 1;
    } else {
        set mant = mant | ((1 as u64) << 52);
    };
    mut a = decimal_new[];
    shortest[a, mant, bexp - 1023];
    if[a.nd == 0] {
        set buf[o] = 48; set buf[o + 1] = 46; set buf[o + 2] = 48;
        return o + 3;
    };
    // value = 0.d... * 10^dp; scientific exponent x = dp - 1
    expr x = a.dp - 1;
    if[x >= 0 - 5 && x < 21] {
        if[a.dp <= 0] {
            set buf[o] = 48; set buf[o + 1] = 46;
            set o += 2;
            over[i = 0 until 0 - a.dp] {
                set buf[o] = 48;
                set o += 1;
            };
            over[i = 0 until a.nd] {
                set buf[o] = a.d[i];
                set o += 1;
            };
            return o;
        };
        over[i = 0 until a.dp] {
            if[i < a.nd] { set buf[o] = a.d[i]; } else { set buf[o] = 48; };
            set o += 1;
        };
        set buf[o] = 46;
        set o += 1;
        if[a.nd <= a.dp] {
            set buf[o] = 48;
            return o + 1;
        };
        over[i = a.dp until a.nd] {
            set buf[o] = a.d[i];
            set o += 1;
        };
        return o;
    };
    set buf[o] = a.d[0];
    set o += 1;
    if[a.nd > 1] {
        set buf[o] = 46;
        set o += 1;
        over[i = 1 until a.nd] {
            set buf[o] = a.d[i];
            set o += 1;
        };
    };
    set buf[o] = 101;
    set o += 1;
    mut ex = x;
    if[ex < 0] {
        set buf[o] = 45;
        set ex     = 0 - ex;
    } else {
        set buf[o] = 43;
    };
    set o += 1;
    if[ex >= 100] { set buf[o] = (48 + ex / 100) as u8; set o += 1; };
    if[ex >= 10] { set buf[o] = (48 + (ex / 10) % 10) as u8; set o += 1; };
    set buf[o] = (48 + ex % 10) as u8;
    return o + 1;
}
