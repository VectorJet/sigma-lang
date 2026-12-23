/*
 * std/core/strings — str and byte-character utilities (libsig core;
 * freestanding, no allocation). A str is a fat {data, len} view of bytes;
 * nothing here copies or owns. Searches return the byte index or -1, and
 * the trim functions return sub-views of their argument. Text is treated as
 * bytes (ASCII classification; UTF-8 passes through untouched).
 *
 * Allocating string work (concat, join, builders) lives in std/string, on
 * top of an allocator; this module needs none.
 */

mode[functional];

use[std::core::bytes];

@build[opt = O2]; // searches and parses every program leans on: fast in -O0 builds too (book 24.19)

errset ParseError {
    Empty;
    InvalidDigit;
    Overflow;
}

// ---- byte classification -------------------------------------------------------

func is_space[c: u8] return[bool] {
    return c == 32 || (c >= 9 && c <= 13);
}

func is_digit[c: u8] return[bool] {
    return c >= 48 && c <= 57;
}

func is_upper[c: u8] return[bool] {
    return c >= 65 && c <= 90;
}

func is_lower[c: u8] return[bool] {
    return c >= 97 && c <= 122;
}

func is_alpha[c: u8] return[bool] {
    return is_upper[c] || is_lower[c];
}

func is_alnum[c: u8] return[bool] {
    return is_alpha[c] || is_digit[c];
}

func to_upper[c: u8] return[u8] {
    if[is_lower[c]] {
        return c - 32;
    };
    return c;
}

func to_lower[c: u8] return[u8] {
    if[is_upper[c]] {
        return c + 32;
    };
    return c;
}

// ---- comparison and search -------------------------------------------------------

func len[s: str] return[i64] {
    return s.len as i64;
}

func is_empty[s: str] return[bool] {
    return s.len == 0;
}

func equal[a: str, b: str] return[bool] {
    if[a.len != b.len] {
        return false;
    };
    @unsafe {
        return bytes::equal[bitcast[a.data, i64], bitcast[b.data, i64], a.len as i64];
    };
}

// equal, ignoring ASCII case
func equal_fold[a: str, b: str] return[bool] {
    if[a.len != b.len] {
        return false;
    };
    over[i = 0 until a.len] {
        if[to_lower[a[i]] != to_lower[b[i]]] {
            return false;
        };
    };
    return true;
}

// <0, 0, >0: lexicographic by unsigned byte, then by length
func compare[a: str, b: str] return[i64] {
    mut n = a.len;
    if[b.len < n] {
        set n = b.len;
    };
    @unsafe {
        expr d = bytes::compare[bitcast[a.data, i64], bitcast[b.data, i64], n as i64];
        if[d != 0] {
            return d;
        };
    };
    return (a.len as i64) - (b.len as i64);
}

func starts_with[s: str, prefix: str] return[bool] {
    if[prefix.len > s.len] {
        return false;
    };
    return equal[s[0 until prefix.len], prefix];
}

func ends_with[s: str, suffix: str] return[bool] {
    if[suffix.len > s.len] {
        return false;
    };
    return equal[s[(s.len - suffix.len) until s.len], suffix];
}

func find_byte[s: str, c: u8] return[i64] {
    @unsafe {
        return bytes::find[bitcast[s.data, i64], s.len as i64, c];
    };
}

func rfind_byte[s: str, c: u8] return[i64] {
    mut i = s.len as i64;
    limit[i > 0] {
        set i -= 1;
        if[s[i as u64] == c] {
            return i;
        };
    };
    return 0 - 1;
}

func count_byte[s: str, c: u8] return[i64] {
    mut n: i64 = 0;
    over[i = 0 until s.len] {
        if[s[i] == c] {
            set n += 1;
        };
    };
    return n;
}

// first index of needle in s, or -1 (an empty needle is at 0)
func find[s: str, needle: str] return[i64] {
    if[needle.len == 0] {
        return 0;
    };
    if[needle.len > s.len] {
        return 0 - 1;
    };
    // to each place its first byte occurs, then the rest
    expr last  = (s.len - needle.len) as i64;
    mut i: i64 = 0;
    limit[i <= last] {
        expr k = find_byte[s[i until (last + 1)], needle[0]];
        if[k < 0] {
            return 0 - 1;
        };
        set i += k;
        if[equal[s[i until (i + needle.len as i64)], needle]] {
            return i;
        };
        set i += 1;
    };
    return 0 - 1;
}

func contains[s: str, needle: str] return[bool] {
    return find[s, needle] >= 0;
}

// ---- trimming (views of s) ---------------------------------------------------------

func trim_start[s: str] return[str] {
    mut i: u64 = 0;
    limit[i < s.len && is_space[s[i]]][i += 1] {
    };
    return s[i until s.len];
}

func trim_end[s: str] return[str] {
    mut n = s.len;
    limit[n > 0 && is_space[s[n - 1]]] {
        set n -= 1;
    };
    return s[0 until n];
}

func trim[s: str] return[str] {
    return trim_end[trim_start[s]];
}

// ---- hashing and numbers -------------------------------------------------------------

// FNV-1a, 64 bit
func hash[s: str] return[u64] {
    mut h: u64 = ((0xcbf29ce4 as u64) << 32) | (0x84222325 as u64);
    over[i = 0 until s.len] {
        set h = (h ^^ (s[i] as u64)) *% 1099511628211;
    };
    return h;
}

// decimal, optional leading '-' or '+'; the whole string must be the number
func parse_i64[s: str] return[i64!ParseError] {
    if[s.len == 0] {
        return Err[ParseError.Empty];
    };
    mut i: u64 = 0;
    mut neg    = false;
    if[s[0] == 45 || s[0] == 43] {
        set neg = s[0] == 45;
        set i   = 1;
    };
    if[i == s.len] {
        return Err[ParseError.InvalidDigit];
    };
    // magnitude limit: 2^63 - 1, or 2^63 when negative
    mut limit_v: u64 = 9223372036854775807;
    if[neg] {
        set limit_v = limit_v + 1;
    };
    mut acc: u64 = 0;
    limit[i < s.len][i += 1] {
        if[!is_digit[s[i]]] {
            return Err[ParseError.InvalidDigit];
        };
        expr d = (s[i] - 48) as u64;
        if[acc > (limit_v - d) / 10] {
            return Err[ParseError.Overflow];
        };
        set acc = acc * 10 + d;
    };
    if[acc == 0] {
        return Ok[0];
    };
    if[neg] {
        return Ok[(0 - ((acc - 1) as i64)) - 1];
    };
    return Ok[acc as i64];
}

// write v in decimal at the start of buf; the byte count, or -1 if it does
// not fit
func write_i64[buf: mut slice[u8], v: i64] return[i64] {
    // digits, least significant first, into a scratch of 20
    mut tmp: array[u8, 20];
    mut n: i64 = 0;
    mut m: u64 = 0;
    expr neg   = v < 0;
    if[neg] {
        set m = ((0 - (v + 1)) as u64) + 1;
    } else {
        set m = v as u64;
    };
    if[m == 0] {
        set tmp[0] = 48;
        set n      = 1;
    };
    limit[m > 0] {
        set tmp[n] = ((m % 10) as u8) + 48;
        set m      = m / 10;
        set n += 1;
    };
    mut total = n;
    if[neg] {
        set total += 1;
    };
    if[total > (buf.len as i64)] {
        return 0 - 1;
    };
    mut o: i64 = 0;
    if[neg] {
        set buf[0] = 45;
        set o      = 1;
    };
    mut k = n;
    limit[k > 0] {
        set k -= 1;
        set buf[o] = tmp[k];
        set o += 1;
    };
    return total;
}
