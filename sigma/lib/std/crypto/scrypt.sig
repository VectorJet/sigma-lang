/*
 * std/crypto/scrypt — the scrypt memory-hard KDF (RFC 7914). It needs
 * 128 * r * n bytes of working memory, taken from the allocator you pass
 * and wiped and returned before it returns.
 *
 *   mut key: array[u8, 32];
 *   scrypt::scrypt[password, salt, 32768, 8, 1, key[..], heap::default_allocator[]]?;
 *
 * n must be a power of two greater than 1; r >= 1, p >= 1, and
 * p * r <= 2^30 / 128 (the RFC's bound). Use password::hash for storage.
 */

mode[functional];

use[std::alloc::allocator];
use[alloc_slice from std::alloc::allocator];
use[free_slice from std::alloc::allocator];
use[std::crypto::bits];
use[std::crypto::hash];
use[std::crypto::pbkdf2];
use[std::crypto::ct];
use[std::crypto::error];

// Salsa20/8 core on 16 words in place
func salsa8[b: mut slice[u32]] {
    mut x: array[u32, 16];
    over[i = 0 until 16] {
        set x[i] = b[i];
    };
    over[r = 0 until 4] {
        set x[4]  = x[4] ^^ bits::rotl32[x[0] +% x[12], 7];
        set x[8]  = x[8] ^^ bits::rotl32[x[4] +% x[0], 9];
        set x[12] = x[12] ^^ bits::rotl32[x[8] +% x[4], 13];
        set x[0]  = x[0] ^^ bits::rotl32[x[12] +% x[8], 18];
        set x[9]  = x[9] ^^ bits::rotl32[x[5] +% x[1], 7];
        set x[13] = x[13] ^^ bits::rotl32[x[9] +% x[5], 9];
        set x[1]  = x[1] ^^ bits::rotl32[x[13] +% x[9], 13];
        set x[5]  = x[5] ^^ bits::rotl32[x[1] +% x[13], 18];
        set x[14] = x[14] ^^ bits::rotl32[x[10] +% x[6], 7];
        set x[2]  = x[2] ^^ bits::rotl32[x[14] +% x[10], 9];
        set x[6]  = x[6] ^^ bits::rotl32[x[2] +% x[14], 13];
        set x[10] = x[10] ^^ bits::rotl32[x[6] +% x[2], 18];
        set x[3]  = x[3] ^^ bits::rotl32[x[15] +% x[11], 7];
        set x[7]  = x[7] ^^ bits::rotl32[x[3] +% x[15], 9];
        set x[11] = x[11] ^^ bits::rotl32[x[7] +% x[3], 13];
        set x[15] = x[15] ^^ bits::rotl32[x[11] +% x[7], 18];
        set x[1]  = x[1] ^^ bits::rotl32[x[0] +% x[3], 7];
        set x[2]  = x[2] ^^ bits::rotl32[x[1] +% x[0], 9];
        set x[3]  = x[3] ^^ bits::rotl32[x[2] +% x[1], 13];
        set x[0]  = x[0] ^^ bits::rotl32[x[3] +% x[2], 18];
        set x[6]  = x[6] ^^ bits::rotl32[x[5] +% x[4], 7];
        set x[7]  = x[7] ^^ bits::rotl32[x[6] +% x[5], 9];
        set x[4]  = x[4] ^^ bits::rotl32[x[7] +% x[6], 13];
        set x[5]  = x[5] ^^ bits::rotl32[x[4] +% x[7], 18];
        set x[11] = x[11] ^^ bits::rotl32[x[10] +% x[9], 7];
        set x[8]  = x[8] ^^ bits::rotl32[x[11] +% x[10], 9];
        set x[9]  = x[9] ^^ bits::rotl32[x[8] +% x[11], 13];
        set x[10] = x[10] ^^ bits::rotl32[x[9] +% x[8], 18];
        set x[12] = x[12] ^^ bits::rotl32[x[15] +% x[14], 7];
        set x[13] = x[13] ^^ bits::rotl32[x[12] +% x[15], 9];
        set x[14] = x[14] ^^ bits::rotl32[x[13] +% x[12], 13];
        set x[15] = x[15] ^^ bits::rotl32[x[14] +% x[13], 18];
    };
    over[i = 0 until 16] {
        set b[i] = b[i] +% x[i];
    };
}

// BlockMix: b (32r words) -> y (32r words)
func block_mix[b: slice[u32], y: mut slice[u32], r: i64] {
    mut x: array[u32, 16];
    expr last = ((2 * r - 1) * 16) as u64;
    over[k = 0 until 16] {
        set x[k] = b[last + (k as u64)];
    };
    mut i: i64 = 0;
    limit[i < 2 * r][i += 1] {
        expr off = (i * 16) as u64;
        over[k = 0 until 16] {
            set x[k] = x[k] ^^ b[off + (k as u64)];
        };
        salsa8[x[..]];
        // even blocks to the first half, odd to the second
        mut dst = ((i / 2) * 16) as u64;
        if[i % 2 == 1] {
            set dst = ((r + i / 2) * 16) as u64;
        };
        over[k = 0 until 16] {
            set y[dst + (k as u64)] = x[k];
        };
    };
}

func romix[b: mut slice[u32], v: mut slice[u32], t: mut slice[u32], n: i64, r: i64] {
    expr w     = (32 * r) as u64;
    mut i: i64 = 0;
    limit[i < n][i += 1] {
        expr off = (i as u64) * w;
        over[k = 0 until w] {
            set v[off + k] = b[k];
        };
        block_mix[b, t, r];
        over[k = 0 until w] {
            set b[k] = t[k];
        };
    };
    set i = 0;
    limit[i < n][i += 1] {
        expr j = ((b[((2 * r - 1) * 16) as u64] as i64) & (n - 1)) as u64;
        over[k = 0 until w] {
            set b[k] = b[k] ^^ v[j * w + k];
        };
        block_mix[b, t, r];
        over[k = 0 until w] {
            set b[k] = t[k];
        };
    };
}

func scrypt[
    password: slice[u8],
    salt: slice[u8],
    n: i64,
    r: i64,
    p: i64,
    out: mut slice[u8],
    a: allocator::allocator,
] return[i64!error::CryptoError] {
    if[n < 2 || (n & (n - 1)) != 0 || r < 1 || p < 1 || p * r > 8388608 || out.len == 0] {
        return Err[error::CryptoError.InvalidArgument];
    };
    if[r > 0 && n > 4294967296 / (128 * r)] {
        return Err[error::CryptoError.OutOfMemory];
    };
    expr blen                       = 128 * r * p;
    expr w                          = 32 * r;
    mut res: i64!error::CryptoError = Err[error::CryptoError.OutOfMemory];
    match alloc_slice[u8][a, blen] {
        Ok[bb] => {
            pbkdf2::pbkdf2[hash::Algorithm.Sha256, password, salt, 1, bb]?;
            match alloc_slice[u32][a, w * n + 2 * w] {
                Ok[mem] => {
                    expr vn    = (w * n) as u64;
                    mut q: i64 = 0;
                    limit[q < p][q += 1] {
                        expr base = q * 128 * r;
                        // words of block q into the scratch area after V
                        over[k = 0 until (w as u64)] {
                            set mem[vn + k] = bits::le32[bb, base + (k as i64) * 4];
                        };
                        romix_split[mem, vn, w as u64, n, r];
                        over[k = 0 until (w as u64)] {
                            bits::put_le32[bb, base + (k as i64) * 4, mem[vn + k]];
                        };
                    };
                    set res = pbkdf2::pbkdf2[hash::Algorithm.Sha256, password, bb, 1, out];
                    over[k = 0 until mem.len] {
                        set mem[k] = 0;
                    };
                    free_slice[a, mem];
                },
                Err[e] => {},
            };
            ct::zero[bb];
            free_slice[a, bb];
        },
        Err[e] => {},
    };
    return res;
}

// romix on one buffer: V = mem[0, vn), B = mem[vn, vn + w), T after B
func romix_split[mem: mut slice[u32], vn: u64, w: u64, n: i64, r: i64] {
    romix[mem[vn until vn + w], mem[0 until vn], mem[vn + w until vn + 2 * w], n, r];
}
