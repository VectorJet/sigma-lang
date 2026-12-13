/*
 * std/crypto/pbkdf2 — PBKDF2-HMAC (RFC 8018) over any hash::Algorithm.
 *
 *   mut key: array[u8, 32];
 *   pbkdf2::pbkdf2[hash::Algorithm.Sha256, password, salt, 600000, key[..]]?;
 *
 * For new password storage prefer std::crypto::password (Argon2id).
 */

mode[functional];

use[std::crypto::hash];
use[std::crypto::hmac];
use[std::crypto::ct];
use[std::crypto::error];

// PBKDF2-HMAC; iterations >= 1
func pbkdf2[
    a: hash::Algorithm,
    password: slice[u8],
    salt: slice[u8],
    iterations: i64,
    out: mut slice[u8],
] return[i64!error::CryptoError] {
    if[iterations < 1] {
        return Err[error::CryptoError.InvalidArgument];
    };
    expr hl  = hash::digest_len[a];
    expr hlu = hl as u64;
    expr n   = out.len as i64;
    mut m    = hmac::new[a, password];
    mut u: array[u8, 64];
    mut t: array[u8, 64];
    mut done: i64 = 0;
    mut blk: i64  = 1;
    limit[done < n][blk += 1] {
        mut be: array[u8, 4];
        set be[0] = ((blk >> 24) & 255) as u8;
        set be[1] = ((blk >> 16) & 255) as u8;
        set be[2] = ((blk >> 8) & 255) as u8;
        set be[3] = (blk & 255) as u8;
        m.update[salt];
        m.update[be[..]];
        m.final[u[0 until hlu]];
        over[j = 0 until hlu] {
            set t[j] = u[j];
        };
        mut it: i64 = 1;
        limit[it < iterations][it += 1] {
            m.update[u[0 until hlu]];
            m.final[u[0 until hlu]];
            over[j = 0 until hlu] {
                set t[j] = t[j] ^^ u[j];
            };
        };
        mut k: i64 = 0;
        limit[k < hl && done < n][k += 1] {
            set out[done] = t[k];
            set done += 1;
        };
    };
    ct::zero[u[..]];
    ct::zero[t[..]];
    return Ok[n];
}
