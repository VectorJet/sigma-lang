/*
 * std/crypto/chacha20 — the ChaCha20 stream cipher (RFC 8439: 32-byte key,
 * 12-byte nonce, 32-bit block counter) and XChaCha20 (24-byte nonce via
 * HChaCha20). Encryption and decryption are the same xor.
 *
 *   chacha20::apply[key, nonce, 1, plain, cipher[..]]?;
 *   chacha20::xapply[key, nonce24, 0, data, out[..]]?;
 */

mode[functional];

use[std::crypto::bits];
use[std::crypto::error];
use[std::crypto::ct];

type V = simd[u32, 4];

func splat[x: u32] return[V] {
    mut a: array[u32, 4];
    over[i = 0 until 4] { set a[i] = x; };
    return a as V;
}

func rotv[x: V, n: u32] return[V] {
    return (x << n) | (x >> (32 - n));
}

// four consecutive blocks (counters counter .. counter + 3) at once, one
// block per lane of simd[u32, 4]: w[word * 4 + block] gets output word
// `word` of block `block`
func blocks4[key: slice[u8], counter: u32, nonce: slice[u8], w: mut slice[u32]] {
    mut s: array[V, 16];
    set s[0] = splat[0x61707865];
    set s[1] = splat[0x3320646e];
    set s[2] = splat[0x79622d32];
    set s[3] = splat[0x6b206574];
    over[i = 0 until 8] {
        set s[4 + i] = splat[bits::le32[key, (i as i64) * 4]];
    };
    mut ctr    = splat[0];
    set ctr[0] = counter;
    set ctr[1] = counter +% 1;
    set ctr[2] = counter +% 2;
    set ctr[3] = counter +% 3;
    set s[12]  = ctr;
    set s[13]  = splat[bits::le32[nonce, 0]];
    set s[14]  = splat[bits::le32[nonce, 4]];
    set s[15]  = splat[bits::le32[nonce, 8]];
    mut x0     = s[0]; mut x1 = s[1]; mut x2 = s[2]; mut x3 = s[3];
    mut x4     = s[4]; mut x5 = s[5]; mut x6 = s[6]; mut x7 = s[7];
    mut x8     = s[8]; mut x9 = s[9]; mut x10 = s[10]; mut x11 = s[11];
    mut x12    = s[12]; mut x13 = s[13]; mut x14 = s[14]; mut x15 = s[15];
    over[r = 0 until 10] {
        set x0 = x0 +% x4; set x12 = rotv[x12 ^^ x0, 16]; set x8 = x8 +% x12; set x4 = rotv[x4 ^^ x8, 12];
        set x0 = x0 +% x4; set x12 = rotv[x12 ^^ x0, 8]; set x8 = x8 +% x12; set x4 = rotv[x4 ^^ x8, 7];
        set x1 = x1 +% x5; set x13 = rotv[x13 ^^ x1, 16]; set x9 = x9 +% x13; set x5 = rotv[x5 ^^ x9, 12];
        set x1 = x1 +% x5; set x13 = rotv[x13 ^^ x1, 8]; set x9 = x9 +% x13; set x5 = rotv[x5 ^^ x9, 7];
        set x2 = x2 +% x6; set x14 = rotv[x14 ^^ x2, 16]; set x10 = x10 +% x14; set x6 = rotv[x6 ^^ x10, 12];
        set x2 = x2 +% x6; set x14 = rotv[x14 ^^ x2, 8]; set x10 = x10 +% x14; set x6 = rotv[x6 ^^ x10, 7];
        set x3 = x3 +% x7; set x15 = rotv[x15 ^^ x3, 16]; set x11 = x11 +% x15; set x7 = rotv[x7 ^^ x11, 12];
        set x3 = x3 +% x7; set x15 = rotv[x15 ^^ x3, 8]; set x11 = x11 +% x15; set x7 = rotv[x7 ^^ x11, 7];
        set x0 = x0 +% x5; set x15 = rotv[x15 ^^ x0, 16]; set x10 = x10 +% x15; set x5 = rotv[x5 ^^ x10, 12];
        set x0 = x0 +% x5; set x15 = rotv[x15 ^^ x0, 8]; set x10 = x10 +% x15; set x5 = rotv[x5 ^^ x10, 7];
        set x1 = x1 +% x6; set x12 = rotv[x12 ^^ x1, 16]; set x11 = x11 +% x12; set x6 = rotv[x6 ^^ x11, 12];
        set x1 = x1 +% x6; set x12 = rotv[x12 ^^ x1, 8]; set x11 = x11 +% x12; set x6 = rotv[x6 ^^ x11, 7];
        set x2 = x2 +% x7; set x13 = rotv[x13 ^^ x2, 16]; set x8 = x8 +% x13; set x7 = rotv[x7 ^^ x8, 12];
        set x2 = x2 +% x7; set x13 = rotv[x13 ^^ x2, 8]; set x8 = x8 +% x13; set x7 = rotv[x7 ^^ x8, 7];
        set x3 = x3 +% x4; set x14 = rotv[x14 ^^ x3, 16]; set x9 = x9 +% x14; set x4 = rotv[x4 ^^ x9, 12];
        set x3 = x3 +% x4; set x14 = rotv[x14 ^^ x3, 8]; set x9 = x9 +% x14; set x4 = rotv[x4 ^^ x9, 7];
    };
    store[w, 0, x0 +% s[0]];
    store[w, 4, x1 +% s[1]];
    store[w, 8, x2 +% s[2]];
    store[w, 12, x3 +% s[3]];
    store[w, 16, x4 +% s[4]];
    store[w, 20, x5 +% s[5]];
    store[w, 24, x6 +% s[6]];
    store[w, 28, x7 +% s[7]];
    store[w, 32, x8 +% s[8]];
    store[w, 36, x9 +% s[9]];
    store[w, 40, x10 +% s[10]];
    store[w, 44, x11 +% s[11]];
    store[w, 48, x12 +% s[12]];
    store[w, 52, x13 +% s[13]];
    store[w, 56, x14 +% s[14]];
    store[w, 60, x15 +% s[15]];
}

// the 16 bytes of w[at .. at + 4] in memory order (every target sigil
// supports is little-endian, so these are the words' LE encodings)
func ks16[w: slice[u32], at: u64] return[simd[u8, 16]] {
    if[at + 4 > w.len] {
        panic["chacha20.ks16: out of bounds"];
    };
    mut v: simd[u8, 16];
    // a 16-byte read at w[at]: the four words are in bounds (checked above)
    @unsafe {
        set v = deref[bitcast[addr[w[at]], rawptr], simd[u8, 16]];
    };
    return v;
}

@profile[constant_time, no_alloc, bounded_stack, public[a, b, c, d]]
func qr[x: mut slice[u32], a: u64, b: u64, c: u64, d: u64] {
    set x[a] = x[a] +% x[b];
    set x[d] = bits::rotl32[x[d] ^^ x[a], 16];
    set x[c] = x[c] +% x[d];
    set x[b] = bits::rotl32[x[b] ^^ x[c], 12];
    set x[a] = x[a] +% x[b];
    set x[d] = bits::rotl32[x[d] ^^ x[a], 8];
    set x[c] = x[c] +% x[d];
    set x[b] = bits::rotl32[x[b] ^^ x[c], 7];
}

@profile[constant_time, no_alloc, bounded_stack]
func rounds[x: mut slice[u32]] {
    over[i = 0 until 10] {
        qr[x, 0, 4, 8, 12];
        qr[x, 1, 5, 9, 13];
        qr[x, 2, 6, 10, 14];
        qr[x, 3, 7, 11, 15];
        qr[x, 0, 5, 10, 15];
        qr[x, 1, 6, 11, 12];
        qr[x, 2, 7, 8, 13];
        qr[x, 3, 4, 9, 14];
    };
}

func init_state[st: mut slice[u32], key: slice[u8]] {
    set st[0] = 0x61707865;
    set st[1] = 0x3320646e;
    set st[2] = 0x79622d32;
    set st[3] = 0x6b206574;
    over[i = 0 until 8] {
        set st[4 + i] = bits::le32[key, (i as i64) * 4];
    };
}

// one 64-byte keystream block for (key, counter, nonce)
func block[key: slice[u8], counter: u32, nonce: slice[u8], out: mut slice[u8]] {
    mut st: array[u32, 16];
    init_state[st[..], key];
    set st[12] = counter;
    set st[13] = bits::le32[nonce, 0];
    set st[14] = bits::le32[nonce, 4];
    set st[15] = bits::le32[nonce, 8];
    mut x      = st;
    rounds[x[..]];
    over[i = 0 until 16] {
        bits::put_le32[out, (i as i64) * 4, x[i] +% st[i]];
    };
}

// dst = src ^ keystream starting at block `counter`; dst.len >= src.len
func apply[
    key: slice[u8],
    nonce: slice[u8],
    counter: u32,
    src: slice[u8],
    dst: mut slice[u8],
] return[i64!error::CryptoError] {
    if[key.len != 32 || nonce.len != 12 || dst.len < src.len] {
        return Err[error::CryptoError.InvalidArgument];
    };
    expr n = src.len as i64;
    if[(n + 63) / 64 > 4294967296 - (counter as i64)] {
        return Err[error::CryptoError.InvalidArgument];
    };
    mut ks: array[u8, 64];
    mut ctr    = counter;
    mut i: i64 = 0;
    // four blocks per step on simd[u32, 4] lanes, xored 16 bytes at a time
    mut w4: array[u32, 64];
    mut wt: array[u32, 64];
    limit[i + 256 <= n][i += 256] {
        blocks4[key, ctr, nonce, w4[..]];
        set ctr = ctr +% 4;
        over[b = 0 until 4] {
            over[k = 0 until 16] {
                set wt[b * 16 + k] = w4[k * 4 + b];
            };
        };
        over[c = 0 until 16] {
            expr at = ((i + c * 16) as u64);
            store[dst, at, load[simd[u8, 16], src, at] ^^ ks16[wt[..], (c * 4) as u64]];
        };
    };
    over[q = 0 until 64] {
        set w4[q] = 0;
        set wt[q] = 0;
    };
    limit[i < n][i += 64] {
        block[key, ctr, nonce, ks[..]];
        set ctr    = ctr +% 1;
        mut j: i64 = 0;
        limit[j < 64 && i + j < n][j += 1] {
            set dst[i + j] = src[i + j] ^^ ks[j];
        };
    };
    ct::zero[ks[..]];
    return Ok[n];
}

// HChaCha20: a 32-byte subkey from key and the first 16 nonce bytes
func hchacha20[key: slice[u8], nonce16: slice[u8], out: mut slice[u8]] {
    mut x: array[u32, 16];
    init_state[x[..], key];
    over[i = 0 until 4] {
        set x[12 + i] = bits::le32[nonce16, (i as i64) * 4];
    };
    rounds[x[..]];
    over[i = 0 until 4] {
        bits::put_le32[out, (i as i64) * 4, x[i]];
        bits::put_le32[out, 16 + (i as i64) * 4, x[12 + i]];
    };
}

// XChaCha20 with a 24-byte nonce
func xapply[
    key: slice[u8],
    nonce: slice[u8],
    counter: u32,
    src: slice[u8],
    dst: mut slice[u8],
] return[i64!error::CryptoError] {
    if[key.len != 32 || nonce.len != 24] {
        return Err[error::CryptoError.InvalidArgument];
    };
    mut sub: array[u8, 32];
    hchacha20[key, nonce[0 until 16], sub[..]];
    mut n12: array[u8, 12];
    over[i = 0 until 8] {
        set n12[4 + i] = nonce[16 + i];
    };
    expr r = apply[sub[..], n12[..], counter, src, dst];
    ct::zero[sub[..]];
    return r;
}
