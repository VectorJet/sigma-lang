/*
 * std/crypto/salt — random salts for password hashing and KDFs.
 *
 *   mut s: array[u8, salt::DEFAULT_LEN];
 *   salt::generate[s[..]]?;               // 16 random bytes
 *
 * A salt is public; it only has to be unique per stored secret, so it
 * defeats precomputed tables and makes equal passwords hash differently.
 * 16 bytes (128 bits) is the RFC 9106 recommendation; 8 is the minimum
 * Argon2 and scrypt accept here.
 */

mode[functional];

use[std::crypto::random];
use[std::crypto::error];

const DEFAULT_LEN: i64 = 16;
const MIN_LEN: i64     = 8;
const MAX_LEN: i64     = 64;

// fill s (MIN_LEN..MAX_LEN bytes) with fresh random bytes
func generate[s: mut slice[u8]] return[i64!error::CryptoError] {
    if[!valid_len[s.len as i64]] {
        return Err[error::CryptoError.InvalidArgument];
    };
    return random::fill[s];
}

func valid_len[n: i64] return[bool] {
    return n >= MIN_LEN && n <= MAX_LEN;
}

// a salt of DEFAULT_LEN bytes by value
func new[] return[array[u8, 16]!error::CryptoError] {
    mut s: array[u8, 16];
    random::fill[s[..]]?;
    return Ok[s];
}
