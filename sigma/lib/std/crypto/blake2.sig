/*
 * std/crypto/blake2 — BLAKE2b (64-bit, digests 1..64 bytes) and BLAKE2s
 * (32-bit, 1..32 bytes), RFC 7693, with optional keys (a MAC without HMAC).
 *
 *   mut d: array[u8, 32];
 *   blake2::blake2b[data, "", d[..]]?;           // BLAKE2b-256: out.len picks it
 *   mut h = blake2::blake2s_new[32, key]?;
 *   h.update[data];  h.final[d[..]];
 */

mode[functional];

use[std::crypto::bits];
use[std::crypto::error];

expr IVB: array[u64, 8] = [
    0x6a09e667f3bcc908,
    0xbb67ae8584caa73b,
    0x3c6ef372fe94f82b,
    0xa54ff53a5f1d36f1,
    0x510e527fade682d1,
    0x9b05688c2b3e6c1f,
    0x1f83d9abfb41bd6b,
    0x5be0cd19137e2179,
];
expr IVS: array[
    u32,
    8,
] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19];

expr SIGMA: array[u8, 192] = [
    0,
    1,
    2,
    3,
    4,
    5,
    6,
    7,
    8,
    9,
    10,
    11,
    12,
    13,
    14,
    15,
    14,
    10,
    4,
    8,
    9,
    15,
    13,
    6,
    1,
    12,
    0,
    2,
    11,
    7,
    5,
    3,
    11,
    8,
    12,
    0,
    5,
    2,
    15,
    13,
    10,
    14,
    3,
    6,
    7,
    1,
    9,
    4,
    7,
    9,
    3,
    1,
    13,
    12,
    11,
    14,
    2,
    6,
    5,
    10,
    4,
    0,
    15,
    8,
    9,
    0,
    5,
    7,
    2,
    4,
    10,
    15,
    14,
    1,
    11,
    12,
    6,
    8,
    3,
    13,
    2,
    12,
    6,
    10,
    0,
    11,
    8,
    3,
    4,
    13,
    7,
    5,
    15,
    14,
    1,
    9,
    12,
    5,
    1,
    15,
    14,
    13,
    4,
    10,
    0,
    7,
    6,
    3,
    9,
    2,
    8,
    11,
    13,
    11,
    7,
    14,
    12,
    1,
    3,
    9,
    5,
    0,
    15,
    4,
    8,
    6,
    2,
    10,
    6,
    15,
    14,
    9,
    11,
    3,
    0,
    8,
    12,
    2,
    13,
    7,
    1,
    4,
    10,
    5,
    10,
    2,
    8,
    4,
    7,
    6,
    1,
    5,
    15,
    11,
    9,
    14,
    3,
    12,
    13,
    0,
    0,
    1,
    2,
    3,
    4,
    5,
    6,
    7,
    8,
    9,
    10,
    11,
    12,
    13,
    14,
    15,
    14,
    10,
    4,
    8,
    9,
    15,
    13,
    6,
    1,
    12,
    0,
    2,
    11,
    7,
    5,
    3,
];

// ---- BLAKE2b -------------------------------------------------------------------------------------------------------

store Blake2b {
    mut h:      array[u64, 8];
    mut buf:    array[u8, 128];
    mut nbuf:   i64;
    mut t:      u64;
    mut out:    i64;
    mut key:    array[u8, 64];
    mut keylen: i64;

    op reset[self: Blake2b] {
        over[i = 0 until 8] {
            set self.h[i] = IVB[i];
        };
        set self.h[0] = self.h[0] ^^ 0x01010000 ^^ ((self.keylen as u64) << 8) ^^ (self.out as u64);
        set self.nbuf = 0;
        set self.t    = 0;
        if[self.keylen > 0] {
            over[i = 0 until 128] {
                set self.buf[i] = 0;
            };
            over[i = 0 until (self.keylen as u64)] {
                set self.buf[i] = self.key[i];
            };
            set self.nbuf = 128;
        };
    }

    op digest_len[self: Blake2b] return[i64] {
        return self.out;
    }

    op update[self: Blake2b, data: slice[u8]] {
        over[i = 0 until data.len] {
            if[self.nbuf == 128] {
                set self.t = self.t +% 128;
                compress_b[self.h[..], self.buf[..], self.t, false];
                set self.nbuf = 0;
            };
            set self.buf[self.nbuf] = data[i];
            set self.nbuf += 1;
        };
    }

    op final[self: Blake2b, out: mut slice[u8]] {
        set self.t = self.t +% (self.nbuf as u64);
        over[i = (self.nbuf as u64) until 128] {
            set self.buf[i] = 0;
        };
        compress_b[self.h[..], self.buf[..], self.t, true];
        mut w: array[u8, 64];
        over[i = 0 until 8] {
            bits::put_le64[w[..], (i as i64) * 8, self.h[i]];
        };
        over[i = 0 until (self.out as u64)] {
            set out[i] = w[i];
        };
        self.reset[];
    }
}

// out_len in 1..64, key at most 64 bytes ("" for none)
func blake2b_new[out_len: i64, key: slice[u8]] return[Blake2b!error::CryptoError] {
    if[out_len < 1 || out_len > 64 || key.len > 64] {
        return Err[error::CryptoError.InvalidArgument];
    };
    mut s = Blake2b[nbuf = 0, t = 0, out = out_len, keylen = key.len as i64];
    over[i = 0 until key.len] {
        set s.key[i] = key[i];
    };
    s.reset[];
    return Ok[s];
}

// unkeyed, out_len already known to be in 1..64
func blake2b_unkeyed[out_len: i64] return[Blake2b] {
    mut s = Blake2b[nbuf = 0, t = 0, out = out_len, keylen = 0];
    s.reset[];
    return s;
}

func gb[v: mut slice[u64], a: u64, b: u64, c: u64, d: u64, x: u64, y: u64] {
    set v[a] = v[a] +% v[b] +% x;
    set v[d] = bits::rotr64[v[d] ^^ v[a], 32];
    set v[c] = v[c] +% v[d];
    set v[b] = bits::rotr64[v[b] ^^ v[c], 24];
    set v[a] = v[a] +% v[b] +% y;
    set v[d] = bits::rotr64[v[d] ^^ v[a], 16];
    set v[c] = v[c] +% v[d];
    set v[b] = bits::rotr64[v[b] ^^ v[c], 63];
}

type V64 = simd[u64, 4];
type V32 = simd[u32, 4];

func rotr_v64[x: V64, n: u64] return[V64] {
    return (x >> n) | (x << (64 - n));
}

func rotr_v32[x: V32, n: u32] return[V32] {
    return (x >> n) | (x << (32 - n));
}

// lanes m[SIGMA[s + o]], m[SIGMA[s + o + 2]], ... (one message word per column)
func pick64[m: slice[u64], s: u64, o: u64] return[V64] {
    mut a: array[u64, 4];
    over[i = 0 until 4] {
        set a[i] = m[SIGMA[s + o + 2 * (i as u64)]];
    };
    return a as V64;
}

func pick32[m: slice[u32], s: u64, o: u64] return[V32] {
    mut a: array[u32, 4];
    over[i = 0 until 4] {
        set a[i] = m[SIGMA[s + o + 2 * (i as u64)]];
    };
    return a as V32;
}

// the compression on rows: v0..v3, v4..v7, v8..v11, v12..v15 are four
// simd[u64, 4] values, so each G step works on four columns (then four
// diagonals, after rotating rows 1-3 by one, two and three lanes) at once
func compress_b[h: mut slice[u64], blk: slice[u8], t: u64, last: bool] {
    mut m: array[u64, 16];
    over[i = 0 until 16] {
        set m[i] = bits::le64[blk, (i as i64) * 8];
    };
    mut iv: array[u64, 8];
    over[i = 0 until 8] {
        set iv[i] = IVB[i];
    };
    set iv[4] = iv[4] ^^ t;
    if[last] {
        set iv[6] = ~iv[6];
    };
    expr h0 = load[V64, h, 0];
    expr h1 = load[V64, h, 4];
    mut a   = h0;
    mut b   = h1;
    mut c   = load[V64, iv, 0];
    mut d   = load[V64, iv, 4];
    over[r = 0 until 12] {
        expr s = (r * 16) as u64;
        set a  = a +% b +% pick64[m[..], s, 0];
        set d  = rotr_v64[d ^^ a, 32];
        set c  = c +% d;
        set b  = rotr_v64[b ^^ c, 24];
        set a  = a +% b +% pick64[m[..], s, 1];
        set d  = rotr_v64[d ^^ a, 16];
        set c  = c +% d;
        set b  = rotr_v64[b ^^ c, 63];
        set b  = shuffle[b, b, [1, 2, 3, 0]];
        set c  = shuffle[c, c, [2, 3, 0, 1]];
        set d  = shuffle[d, d, [3, 0, 1, 2]];
        set a  = a +% b +% pick64[m[..], s, 8];
        set d  = rotr_v64[d ^^ a, 32];
        set c  = c +% d;
        set b  = rotr_v64[b ^^ c, 24];
        set a  = a +% b +% pick64[m[..], s, 9];
        set d  = rotr_v64[d ^^ a, 16];
        set c  = c +% d;
        set b  = rotr_v64[b ^^ c, 63];
        set b  = shuffle[b, b, [3, 0, 1, 2]];
        set c  = shuffle[c, c, [2, 3, 0, 1]];
        set d  = shuffle[d, d, [1, 2, 3, 0]];
    };
    store[h, 0, h0 ^^ a ^^ c];
    store[h, 4, h1 ^^ b ^^ d];
}

// ---- BLAKE2s -------------------------------------------------------------------------------------------------------

store Blake2s {
    mut h:      array[u32, 8];
    mut buf:    array[u8, 64];
    mut nbuf:   i64;
    mut t:      u64;
    mut out:    i64;
    mut key:    array[u8, 32];
    mut keylen: i64;

    op reset[self: Blake2s] {
        over[i = 0 until 8] {
            set self.h[i] = IVS[i];
        };
        set self.h[0] = self.h[0] ^^ 0x01010000 ^^ ((self.keylen as u32) << 8) ^^ (self.out as u32);
        set self.nbuf = 0;
        set self.t    = 0;
        if[self.keylen > 0] {
            over[i = 0 until 64] {
                set self.buf[i] = 0;
            };
            over[i = 0 until (self.keylen as u64)] {
                set self.buf[i] = self.key[i];
            };
            set self.nbuf = 64;
        };
    }

    op digest_len[self: Blake2s] return[i64] {
        return self.out;
    }

    op update[self: Blake2s, data: slice[u8]] {
        over[i = 0 until data.len] {
            if[self.nbuf == 64] {
                set self.t = self.t +% 64;
                compress_s[self.h[..], self.buf[..], self.t, false];
                set self.nbuf = 0;
            };
            set self.buf[self.nbuf] = data[i];
            set self.nbuf += 1;
        };
    }

    op final[self: Blake2s, out: mut slice[u8]] {
        set self.t = self.t +% (self.nbuf as u64);
        over[i = (self.nbuf as u64) until 64] {
            set self.buf[i] = 0;
        };
        compress_s[self.h[..], self.buf[..], self.t, true];
        mut w: array[u8, 32];
        over[i = 0 until 8] {
            bits::put_le32[w[..], (i as i64) * 4, self.h[i]];
        };
        over[i = 0 until (self.out as u64)] {
            set out[i] = w[i];
        };
        self.reset[];
    }
}

func blake2s_new[out_len: i64, key: slice[u8]] return[Blake2s!error::CryptoError] {
    if[out_len < 1 || out_len > 32 || key.len > 32] {
        return Err[error::CryptoError.InvalidArgument];
    };
    mut s = Blake2s[nbuf = 0, t = 0, out = out_len, keylen = key.len as i64];
    over[i = 0 until key.len] {
        set s.key[i] = key[i];
    };
    s.reset[];
    return Ok[s];
}

// unkeyed, out_len already known to be in 1..32
func blake2s_unkeyed[out_len: i64] return[Blake2s] {
    mut s = Blake2s[nbuf = 0, t = 0, out = out_len, keylen = 0];
    s.reset[];
    return s;
}

func gs[v: mut slice[u32], a: u64, b: u64, c: u64, d: u64, x: u32, y: u32] {
    set v[a] = v[a] +% v[b] +% x;
    set v[d] = bits::rotr32[v[d] ^^ v[a], 16];
    set v[c] = v[c] +% v[d];
    set v[b] = bits::rotr32[v[b] ^^ v[c], 12];
    set v[a] = v[a] +% v[b] +% y;
    set v[d] = bits::rotr32[v[d] ^^ v[a], 8];
    set v[c] = v[c] +% v[d];
    set v[b] = bits::rotr32[v[b] ^^ v[c], 7];
}

func compress_s[h: mut slice[u32], blk: slice[u8], t: u64, last: bool] {
    mut m: array[u32, 16];
    over[i = 0 until 16] {
        set m[i] = bits::le32[blk, (i as i64) * 4];
    };
    mut iv: array[u32, 8];
    over[i = 0 until 8] {
        set iv[i] = IVS[i];
    };
    set iv[4] = iv[4] ^^ ((t & 4294967295) as u32);
    set iv[5] = iv[5] ^^ ((t >> 32) as u32);
    if[last] {
        set iv[6] = ~iv[6];
    };
    expr h0 = load[V32, h, 0];
    expr h1 = load[V32, h, 4];
    mut a   = h0;
    mut b   = h1;
    mut c   = load[V32, iv, 0];
    mut d   = load[V32, iv, 4];
    over[r = 0 until 10] {
        expr s = (r * 16) as u64;
        set a  = a +% b +% pick32[m[..], s, 0];
        set d  = rotr_v32[d ^^ a, 16];
        set c  = c +% d;
        set b  = rotr_v32[b ^^ c, 12];
        set a  = a +% b +% pick32[m[..], s, 1];
        set d  = rotr_v32[d ^^ a, 8];
        set c  = c +% d;
        set b  = rotr_v32[b ^^ c, 7];
        set b  = shuffle[b, b, [1, 2, 3, 0]];
        set c  = shuffle[c, c, [2, 3, 0, 1]];
        set d  = shuffle[d, d, [3, 0, 1, 2]];
        set a  = a +% b +% pick32[m[..], s, 8];
        set d  = rotr_v32[d ^^ a, 16];
        set c  = c +% d;
        set b  = rotr_v32[b ^^ c, 12];
        set a  = a +% b +% pick32[m[..], s, 9];
        set d  = rotr_v32[d ^^ a, 8];
        set c  = c +% d;
        set b  = rotr_v32[b ^^ c, 7];
        set b  = shuffle[b, b, [3, 0, 1, 2]];
        set c  = shuffle[c, c, [2, 3, 0, 1]];
        set d  = shuffle[d, d, [1, 2, 3, 0]];
    };
    store[h, 0, h0 ^^ a ^^ c];
    store[h, 4, h1 ^^ b ^^ d];
}

// ---- one-shot ------------------------------------------------------------------------------------------------------

// BLAKE2b with digest length out.len
func blake2b[data: slice[u8], key: slice[u8], out: mut slice[u8]] return[i64!error::CryptoError] {
    mut s = blake2b_new[out.len as i64, key]?;
    s.update[data];
    s.final[out];
    return Ok[out.len as i64];
}

func blake2s[data: slice[u8], key: slice[u8], out: mut slice[u8]] return[i64!error::CryptoError] {
    mut s = blake2s_new[out.len as i64, key]?;
    s.update[data];
    s.final[out];
    return Ok[out.len as i64];
}
