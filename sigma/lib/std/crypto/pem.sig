/*
 * std/crypto/pem — PEM armour (RFC 7468): DER bytes as base64 between
 * "-----BEGIN LABEL-----" and "-----END LABEL-----" lines.
 *
 *   expr n = pem::encode["PUBLIC KEY", der, out[..]]?;     // 64-column lines
 *   mut b = pem::block[];
 *   expr m = pem::decode[text, der[..], b]?;               // first block
 *   // text[b.label_at until b.label_at + b.label_len] is its label,
 *   // b.next where the following block can be searched from
 *
 * decode skips text before BEGIN and whitespace inside the body, and
 * requires the END label to match.
 */

mode[functional];

use[std::crypto::base64];
use[std::crypto::error];

store Block {
    mut label_at:  i64;
    mut label_len: i64;
    mut der_len:   i64;
    mut next:      i64;
}

func block[] return[Block] {
    return Block[label_at = 0, label_len = 0, der_len = 0, next = 0];
}

func put[out: mut slice[u8], at: i64, s: slice[u8]] return[i64!error::CryptoError] {
    if[at + (s.len as i64) > (out.len as i64)] {
        return Err[error::CryptoError.BufferTooSmall];
    };
    over[i = 0 until s.len] {
        set out[(at as u64) + i] = s[i];
    };
    return Ok[at + (s.len as i64)];
}

func encoded_len[label: str, n: i64] return[i64] {
    expr b     = ((n + 2) / 3) * 4;
    expr lines = (b + 63) / 64;
    expr ll    = (label as slice[u8]).len as i64;
    return 2 * ll + 30 + b + lines;
}

func encode[label: str, der: slice[u8], out: mut slice[u8]] return[i64!error::CryptoError] {
    expr lb    = label as slice[u8];
    mut at     = put[out, 0, "-----BEGIN " as slice[u8]]?;
    set at     = put[out, at, lb]?;
    set at     = put[out, at, "-----\n" as slice[u8]]?;
    mut i: i64 = 0;
    expr n     = der.len as i64;
    limit[i < n][i += 48] {
        mut e = i + 48;
        if[e > n] {
            set e = n;
        };
        if[at + 66 > (out.len as i64)] {
            return Err[error::CryptoError.BufferTooSmall];
        };
        match base64::encode[
            der[(i as u64) until (e as u64)],
            out[(at as u64) until out.len],
            base64::Alphabet.Standard,
        ] {
            Ok[k] => { set at += k; },
            Err[x] => { return Err[error::CryptoError.BufferTooSmall]; },
        };
        set at = put[out, at, "\n" as slice[u8]]?;
    };
    set at = put[out, at, "-----END " as slice[u8]]?;
    set at = put[out, at, lb]?;
    return put[out, at, "-----\n" as slice[u8]];
}

// index of needle in h at or after from, or -1
func find[h: slice[u8], needle: slice[u8], from: i64] return[i64] {
    expr n = h.len as i64;
    expr m = needle.len as i64;
    mut i  = from;
    limit[i + m <= n][i += 1] {
        mut ok     = true;
        mut j: i64 = 0;
        limit[ok && j < m][j += 1] {
            if[h[i + j] != needle[j]] {
                set ok = false;
            };
        };
        if[ok] {
            return i;
        };
    };
    return 0 - 1;
}

func decode[text: str, der: mut slice[u8], b: Block] return[i64!error::CryptoError] {
    return decode_from[text, b.next, der, b];
}

// the first block at or after byte `from`
func decode_from[text: str, from: i64, der: mut slice[u8], b: Block] return[i64!error::CryptoError] {
    expr t     = text as slice[u8];
    expr dash  = "-----" as slice[u8];
    expr begin = find[t, "-----BEGIN " as slice[u8], from];
    if[begin < 0] {
        return Err[error::CryptoError.Malformed];
    };
    expr la = begin + 11;
    expr le = find[t, dash, la];
    if[le < 0] {
        return Err[error::CryptoError.Malformed];
    };
    expr body = le + 5;
    expr endm = find[t, "-----END " as slice[u8], body];
    if[endm < 0] {
        return Err[error::CryptoError.Malformed];
    };
    // END label must match
    expr ll = le - la;
    expr ea = endm + 9;
    if[ea + ll + 5 > (t.len as i64)] {
        return Err[error::CryptoError.Malformed];
    };
    over[i = 0 until (ll as u64)] {
        if[t[(la as u64) + i] != t[(ea as u64) + i]] {
            return Err[error::CryptoError.Malformed];
        };
    };
    if[find[t, dash, ea + ll] != ea + ll] {
        return Err[error::CryptoError.Malformed];
    };
    // gather base64 characters, then decode them in groups of 4
    mut q: array[u8, 4];
    mut nq: i64 = 0;
    mut o: i64  = 0;
    mut pos     = body;
    limit[pos < endm][pos += 1] {
        expr c = t[pos];
        if[c == 32 || c == 9 || c == 10 || c == 13] {
            continue;
        };
        set q[nq] = c;
        set nq += 1;
        if[nq == 4] {
            if[o + 3 > (der.len as i64)] {
                return Err[error::CryptoError.BufferTooSmall];
            };
            match base64::decode[q[..], der[(o as u64) until der.len], base64::Alphabet.Standard] {
                Ok[k] => { set o += k; },
                Err[x] => { return Err[error::CryptoError.Malformed]; },
            };
            set nq = 0;
        };
    };
    if[nq != 0] {
        return Err[error::CryptoError.Malformed];
    };
    set b.label_at  = la;
    set b.label_len = ll;
    set b.der_len   = o;
    set b.next      = ea + ll + 5;
    return Ok[o];
}
