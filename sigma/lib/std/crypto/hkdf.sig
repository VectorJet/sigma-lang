/*
 * std/crypto/hkdf — HKDF (RFC 5869) over any hash::Algorithm: stretch a
 * strong secret (a DH output, a master key) into independent keys.
 *
 *   mut key: array[u8, 32];
 *   hkdf::hkdf[hash::Algorithm.Sha256, salt, ikm, "app v1 enc" as slice[u8], key[..]]?;
 */

mode[functional];

use[std::crypto::hash];
use[std::crypto::hmac];
use[std::crypto::ct];
use[std::crypto::error];

// PRK = HMAC(salt, ikm); prk gets hash::digest_len[a] bytes. An empty salt
// means digest_len zero bytes, as the RFC says.
func hkdf_extract[a: hash::Algorithm, salt: slice[u8], ikm: slice[u8], prk: mut slice[u8]] {
    mut z: array[u8, 64];
    if[salt.len == 0] {
        hmac::hmac[a, z[0 until (hash::digest_len[a] as u64)], ikm, prk];
    } else {
        hmac::hmac[a, salt, ikm, prk];
    };
}

// fill out (at most 255 * digest_len bytes) from prk and info
func hkdf_expand[
    a: hash::Algorithm,
    prk: slice[u8],
    info: slice[u8],
    out: mut slice[u8],
] return[i64!error::CryptoError] {
    expr hl = hash::digest_len[a];
    expr n  = out.len as i64;
    if[n > 255 * hl] {
        return Err[error::CryptoError.InvalidArgument];
    };
    mut m = hmac::new[a, prk];
    mut t: array[u8, 64];
    mut tlen: i64 = 0;
    mut done: i64 = 0;
    mut ctr: i64  = 1;
    limit[done < n][ctr += 1] {
        m.update[t[0 until (tlen as u64)]];
        m.update[info];
        mut c: array[u8, 1];
        set c[0] = ctr as u8;
        m.update[c[..]];
        m.final[t[..]];
        set tlen   = hl;
        mut k: i64 = 0;
        limit[k < hl && done < n][k += 1] {
            set out[done] = t[k];
            set done += 1;
        };
    };
    ct::zero[t[..]];
    return Ok[n];
}

func hkdf[
    a: hash::Algorithm,
    salt: slice[u8],
    ikm: slice[u8],
    info: slice[u8],
    out: mut slice[u8],
] return[i64!error::CryptoError] {
    mut prk: array[u8, 64];
    expr hl = hash::digest_len[a] as u64;
    hkdf_extract[a, salt, ikm, prk[0 until hl]];
    expr r = hkdf_expand[a, prk[0 until hl], info, out];
    ct::zero[prk[..]];
    return r;
}
