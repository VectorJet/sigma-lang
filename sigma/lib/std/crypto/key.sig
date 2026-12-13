/*
 * std/crypto/key — symmetric secret keys: generation, derivation and
 * wiping. A Key holds up to 64 bytes in a store whose bytes stay private;
 * it hands them out only by copying into a caller buffer.
 *
 *   mut k = key::generate[32]?;
 *   mut enc = k.derive["myapp v1 encryption", 32]?;   // HKDF-SHA256
 *   enc.copy_to[buf[..]];
 *   k.wipe[];
 *
 *   mut pk = key::from_password[password, salt, 32, heap::default_allocator[]]?;  // Argon2id
 */

mode[functional];

use[std::alloc::allocator];
use[std::crypto::random];
use[std::crypto::hash];
use[std::crypto::hkdf];
use[std::crypto::argon2];
use[std::crypto::ct];
use[std::crypto::error];

const MAX_LEN: i64 = 64;

store Key {
    mut b:   array[u8, 64];
    mut len: i64;

    op length[self: Key] return[i64] {
        return self.len;
    }

    // copy the key into out (out.len >= length[]); returns the length
    op copy_to[self: Key, out: mut slice[u8]] return[i64!error::CryptoError] {
        if[(out.len as i64) < self.len] {
            return Err[error::CryptoError.BufferTooSmall];
        };
        over[i = 0 until (self.len as u64)] {
            set out[i] = self.b[i];
        };
        return Ok[self.len];
    }

    // constant-time comparison
    op equals[self: Key, other: Key] return[bool] {
        if[self.len != other.len] {
            return false;
        };
        return ct::eq[self.b[0 until (self.len as u64)], other.b[0 until (other.len as u64)]];
    }

    // a subkey bound to a context label (HKDF-SHA256, no salt)
    op derive[self: Key, context: str, n: i64] return[Key!error::CryptoError] {
        if[n < 1 || n > MAX_LEN] {
            return Err[error::CryptoError.InvalidArgument];
        };
        mut k = Key[len = n];
        hkdf::hkdf[
            hash::Algorithm.Sha256,
            "" as slice[u8],
            self.b[0 until (self.len as u64)],
            context as slice[u8],
            k.b[0 until (n as u64)],
        ]?;
        return Ok[k];
    }

    op wipe[self: Key] {
        ct::zero[self.b[..]];
        set self.len = 0;
    }
}

// n fresh random bytes (1..64)
func generate[n: i64] return[Key!error::CryptoError] {
    if[n < 1 || n > MAX_LEN] {
        return Err[error::CryptoError.InvalidArgument];
    };
    mut k = Key[len = n];
    random::fill[k.b[0 until (n as u64)]]?;
    return Ok[k];
}

func from_bytes[b: slice[u8]] return[Key!error::CryptoError] {
    if[b.len < 1 || (b.len as i64) > MAX_LEN] {
        return Err[error::CryptoError.InvalidArgument];
    };
    mut k = Key[len = b.len as i64];
    over[i = 0 until b.len] {
        set k.b[i] = b[i];
    };
    return Ok[k];
}

// a key stretched from a password with Argon2id (t = 2, m = 19 MiB, p = 1)
func from_password[
    password: slice[u8],
    salt: slice[u8],
    n: i64,
    a: allocator::allocator,
] return[Key!error::CryptoError] {
    if[n < 4 || n > MAX_LEN] {
        return Err[error::CryptoError.InvalidArgument];
    };
    mut k  = Key[len = n];
    expr p = argon2::Params[variant = argon2::Variant.Id, t = 2, m = 19456, lanes = 1];
    argon2::hash[p, password, salt, "" as slice[u8], "" as slice[u8], k.b[0 until (n as u64)], a]?;
    return Ok[k];
}
