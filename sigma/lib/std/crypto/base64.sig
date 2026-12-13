/*
 * std/crypto/base64 — RFC 4648 base64: the standard alphabet with '='
 * padding and the URL-safe alphabet without padding (JWTs, PKCE).
 * Encodes into and decodes from caller buffers.
 *
 *   mut s: array[u8, 64];
 *   expr n = base64::encode[data, s[..], base64::Alphabet.Standard]?;
 *   expr m = base64::decode[text, out[..], base64::Alphabet.UrlNoPad]?;
 *
 * decode accepts input with or without padding for either alphabet and
 * rejects characters outside it (no whitespace skipping).
 */

mode[functional];

use[std::core::errors];

store[enum] Alphabet {
    Standard;      // A-Z a-z 0-9 + /, padded
    StandardNoPad; // the same alphabet, no padding (PHC password strings)
    UrlNoPad;      // A-Z a-z 0-9 - _, no padding
}

expr STD: str = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
expr URL: str = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";

func encoded_len[n: i64, a: Alphabet] return[i64] {
    if[a == Alphabet.Standard] {
        return ((n + 2) / 3) * 4;
    };
    return (n * 4 + 2) / 3;
}

// upper bound on decoded bytes for n input characters
func decoded_len[n: i64] return[i64] {
    return (n * 3) / 4 + 2;
}

func sym[v: u32, a: Alphabet] return[u8] {
    if[a != Alphabet.UrlNoPad] {
        return STD[(v & 63) as u64];
    };
    return URL[(v & 63) as u64];
}

func encode[src: slice[u8], dst: mut slice[u8], a: Alphabet] return[i64!errors::CoreError] {
    expr n = src.len as i64;
    if[(dst.len as i64) < encoded_len[n, a]] {
        return Err[errors::CoreError.OutOfBounds];
    };
    mut o: i64 = 0;
    mut i: i64 = 0;
    limit[i + 3 <= n][i += 3] {
        expr v         = ((src[i] as u32) << 16) | ((src[i + 1] as u32) << 8) | (src[i + 2] as u32);
        set dst[o]     = sym[v >> 18, a];
        set dst[o + 1] = sym[v >> 12, a];
        set dst[o + 2] = sym[v >> 6, a];
        set dst[o + 3] = sym[v, a];
        set o += 4;
    };
    expr rest = n - i;
    if[rest > 0] {
        mut v = (src[i] as u32) << 16;
        if[rest == 2] {
            set v = v | ((src[i + 1] as u32) << 8);
        };
        set dst[o]     = sym[v >> 18, a];
        set dst[o + 1] = sym[v >> 12, a];
        set o += 2;
        if[rest == 2] {
            set dst[o] = sym[v >> 6, a];
            set o += 1;
        };
        if[a == Alphabet.Standard] {
            limit[o % 4 != 0] {
                set dst[o] = 61;
                set o += 1;
            };
        };
    };
    return Ok[o];
}

// 6-bit value of c in either alphabet's distinct symbols, or -1
func value[c: u8, a: Alphabet] return[i64] {
    if[c >= 65 && c <= 90] {
        return (c as i64) - 65;
    };
    if[c >= 97 && c <= 122] {
        return (c as i64) - 71;
    };
    if[c >= 48 && c <= 57] {
        return (c as i64) + 4;
    };
    if[a != Alphabet.UrlNoPad] {
        if[c == 43] { return 62; };
        if[c == 47] { return 63; };
    } else {
        if[c == 45] { return 62; };
        if[c == 95] { return 63; };
    };
    return 0 - 1;
}

func decode[src: slice[u8], dst: mut slice[u8], a: Alphabet] return[i64!errors::CoreError] {
    mut n = src.len as i64;
    limit[n > 0 && src[n - 1] == 61] {
        set n -= 1;
    };
    if[(src.len as i64) - n > 2 || n % 4 == 1] {
        return Err[errors::CoreError.InvalidArgument];
    };
    if[(dst.len as i64) < (n * 3) / 4] {
        return Err[errors::CoreError.OutOfBounds];
    };
    mut acc: u32 = 0;
    mut nb: i64  = 0;
    mut o: i64   = 0;
    mut i: i64   = 0;
    limit[i < n][i += 1] {
        expr v = value[src[i], a];
        if[v < 0] {
            return Err[errors::CoreError.InvalidArgument];
        };
        set acc = (acc << 6) | (v as u32);
        set nb += 6;
        if[nb >= 8] {
            set nb -= 8;
            set dst[o] = ((acc >> (nb as u32)) & 255) as u8;
            set o += 1;
        };
    };
    // leftover bits must be zero (canonical encoding)
    if[(acc & ((1 << (nb as u32)) - 1)) != 0] {
        return Err[errors::CoreError.InvalidArgument];
    };
    return Ok[o];
}
