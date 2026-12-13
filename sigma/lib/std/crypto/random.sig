/*
 * std/crypto/random — the kernel CSPRNG (getrandom(2)). Use it for keys,
 * nonces and salts; it blocks only before the kernel pool is first seeded.
 *
 *   mut salt: array[u8, 16];
 *   random::fill[salt[..]]?;
 *   expr n = random::below[6]?;    // uniform in [0, 6)
 */

mode[functional];

use[std::platform::syscall::calls];
use[std::crypto::error];

const EINTR: i64 = 4;

// fill buf with random bytes
func fill[buf: mut slice[u8]] return[i64!error::CryptoError] {
    expr n        = buf.len as i64;
    mut done: i64 = 0;
    limit[done < n] {
        mut r: i64 = 0;
        @unsafe {
            set r = calls::sys_getrandom[bitcast[addr[buf[done]], i64], n - done, 0];
        };
        if[r < 0] {
            if[r != 0 - EINTR] {
                return Err[error::CryptoError.RandomUnavailable];
            };
        } else {
            set done += r;
        };
    };
    return Ok[n];
}

func next_u64[] return[u64!error::CryptoError] {
    mut b: array[u8, 8];
    fill[b[..]]?;
    mut v: u64 = 0;
    over[i = 0 until 8] {
        set v = (v << 8) | (b[i] as u64);
    };
    return Ok[v];
}

// uniform in [0, n) for n > 0 (rejection sampling, no modulo bias)
func below[n: u64] return[u64!error::CryptoError] {
    if[n == 0] {
        return Err[error::CryptoError.InvalidArgument];
    };
    expr lim = (0 -% n) % n; // 2^64 mod n
    limit {
        expr v = next_u64[]?;
        if[v >= lim] {
            return Ok[v % n];
        };
    };
    return Ok[0];
}
