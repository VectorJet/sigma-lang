/*
 * std/crypto/sha2 — SHA-224, SHA-256, SHA-384, SHA-512 and SHA-512/256
 * (FIPS 180-4). Streaming state plus one-shot helpers:
 *
 *   mut h = sha2::sha256_new[];
 *   h.update[part1];  h.update[part2];
 *   mut d: array[u8, 32];
 *   h.final[d[..]];
 *
 *   sha2::sha256[msg, d[..]];          // one shot
 *
 * final writes digest_len[] bytes and leaves the state reset for reuse.
 */

mode[functional];

use[std::crypto::bits];

expr K256: array[u32, 64] = [
    0x428a2f98,
    0x71374491,
    0xb5c0fbcf,
    0xe9b5dba5,
    0x3956c25b,
    0x59f111f1,
    0x923f82a4,
    0xab1c5ed5,
    0xd807aa98,
    0x12835b01,
    0x243185be,
    0x550c7dc3,
    0x72be5d74,
    0x80deb1fe,
    0x9bdc06a7,
    0xc19bf174,
    0xe49b69c1,
    0xefbe4786,
    0x0fc19dc6,
    0x240ca1cc,
    0x2de92c6f,
    0x4a7484aa,
    0x5cb0a9dc,
    0x76f988da,
    0x983e5152,
    0xa831c66d,
    0xb00327c8,
    0xbf597fc7,
    0xc6e00bf3,
    0xd5a79147,
    0x06ca6351,
    0x14292967,
    0x27b70a85,
    0x2e1b2138,
    0x4d2c6dfc,
    0x53380d13,
    0x650a7354,
    0x766a0abb,
    0x81c2c92e,
    0x92722c85,
    0xa2bfe8a1,
    0xa81a664b,
    0xc24b8b70,
    0xc76c51a3,
    0xd192e819,
    0xd6990624,
    0xf40e3585,
    0x106aa070,
    0x19a4c116,
    0x1e376c08,
    0x2748774c,
    0x34b0bcb5,
    0x391c0cb3,
    0x4ed8aa4a,
    0x5b9cca4f,
    0x682e6ff3,
    0x748f82ee,
    0x78a5636f,
    0x84c87814,
    0x8cc70208,
    0x90befffa,
    0xa4506ceb,
    0xbef9a3f7,
    0xc67178f2,
];

expr K512: array[u64, 80] = [
    0x428a2f98d728ae22,
    0x7137449123ef65cd,
    0xb5c0fbcfec4d3b2f,
    0xe9b5dba58189dbbc,
    0x3956c25bf348b538,
    0x59f111f1b605d019,
    0x923f82a4af194f9b,
    0xab1c5ed5da6d8118,
    0xd807aa98a3030242,
    0x12835b0145706fbe,
    0x243185be4ee4b28c,
    0x550c7dc3d5ffb4e2,
    0x72be5d74f27b896f,
    0x80deb1fe3b1696b1,
    0x9bdc06a725c71235,
    0xc19bf174cf692694,
    0xe49b69c19ef14ad2,
    0xefbe4786384f25e3,
    0x0fc19dc68b8cd5b5,
    0x240ca1cc77ac9c65,
    0x2de92c6f592b0275,
    0x4a7484aa6ea6e483,
    0x5cb0a9dcbd41fbd4,
    0x76f988da831153b5,
    0x983e5152ee66dfab,
    0xa831c66d2db43210,
    0xb00327c898fb213f,
    0xbf597fc7beef0ee4,
    0xc6e00bf33da88fc2,
    0xd5a79147930aa725,
    0x06ca6351e003826f,
    0x142929670a0e6e70,
    0x27b70a8546d22ffc,
    0x2e1b21385c26c926,
    0x4d2c6dfc5ac42aed,
    0x53380d139d95b3df,
    0x650a73548baf63de,
    0x766a0abb3c77b2a8,
    0x81c2c92e47edaee6,
    0x92722c851482353b,
    0xa2bfe8a14cf10364,
    0xa81a664bbc423001,
    0xc24b8b70d0f89791,
    0xc76c51a30654be30,
    0xd192e819d6ef5218,
    0xd69906245565a910,
    0xf40e35855771202a,
    0x106aa07032bbd1b8,
    0x19a4c116b8d2d0c8,
    0x1e376c085141ab53,
    0x2748774cdf8eeb99,
    0x34b0bcb5e19b48a8,
    0x391c0cb3c5c95a63,
    0x4ed8aa4ae3418acb,
    0x5b9cca4f7763e373,
    0x682e6ff3d6b2b8a3,
    0x748f82ee5defb2fc,
    0x78a5636f43172f60,
    0x84c87814a1f0ab72,
    0x8cc702081a6439ec,
    0x90befffa23631e28,
    0xa4506cebde82bde9,
    0xbef9a3f7b2c67915,
    0xc67178f2e372532b,
    0xca273eceea26619c,
    0xd186b8c721c0c207,
    0xeada7dd6cde0eb1e,
    0xf57d4f7fee6ed178,
    0x06f067aa72176fba,
    0x0a637dc5a2c898a6,
    0x113f9804bef90dae,
    0x1b710b35131c471b,
    0x28db77f523047d84,
    0x32caab7b40c72493,
    0x3c9ebe0a15c9bebc,
    0x431d67c49c100d4c,
    0x4cc5d4becb3e42b6,
    0x597f299cfc657e2a,
    0x5fcb6fab3ad6faec,
    0x6c44198c4a475817,
];

expr IV256: array[
    u32,
    8,
] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19];
expr IV224: array[
    u32,
    8,
] = [0xc1059ed8, 0x367cd507, 0x3070dd17, 0xf70e5939, 0xffc00b31, 0x68581511, 0x64f98fa7, 0xbefa4fa4];
expr IV512: array[u64, 8] = [
    0x6a09e667f3bcc908,
    0xbb67ae8584caa73b,
    0x3c6ef372fe94f82b,
    0xa54ff53a5f1d36f1,
    0x510e527fade682d1,
    0x9b05688c2b3e6c1f,
    0x1f83d9abfb41bd6b,
    0x5be0cd19137e2179,
];
expr IV384: array[u64, 8] = [
    0xcbbb9d5dc1059ed8,
    0x629a292a367cd507,
    0x9159015a3070dd17,
    0x152fecd8f70e5939,
    0x67332667ffc00b31,
    0x8eb44a8768581511,
    0xdb0c2e0d64f98fa7,
    0x47b5481dbefa4fa4,
];
expr IV512_256: array[u64, 8] = [
    0x22312194fc2bf72c,
    0x9f555fa3c84c64c2,
    0x2393b86b6f53b151,
    0x963877195940eabd,
    0x96283ee2a88effe3,
    0xbe5e1e2553863992,
    0x2b0199fc2c85b8aa,
    0x0eb72ddc81c52ca2,
];

// ---- SHA-224 / SHA-256 ---------------------------------------------------------------------------------------------

store Sha256 {
    mut h:     array[u32, 8];
    mut buf:   array[u8, 64];
    mut nbuf:  i64;
    mut total: u64;
    mut out:   i64; // digest bytes: 28 or 32

    op reset[self: Sha256] {
        over[i = 0 until 8] {
            if[self.out == 28] {
                set self.h[i] = IV224[i];
            } else {
                set self.h[i] = IV256[i];
            };
        };
        set self.nbuf  = 0;
        set self.total = 0;
    }

    op digest_len[self: Sha256] return[i64] {
        return self.out;
    }

    op update[self: Sha256, data: slice[u8]] {
        expr n         = data.len as i64;
        set self.total = self.total +% (n as u64);
        mut i: i64     = 0;
        if[self.nbuf > 0] {
            limit[i < n && self.nbuf < 64][i += 1] {
                set self.buf[self.nbuf] = data[i];
                set self.nbuf += 1;
            };
            if[self.nbuf < 64] {
                return;
            };
            block256[self.h[..], self.buf[..], 0];
            set self.nbuf = 0;
        };
        limit[i + 64 <= n][i += 64] {
            block256[self.h[..], data, i];
        };
        limit[i < n][i += 1] {
            set self.buf[self.nbuf] = data[i];
            set self.nbuf += 1;
        };
    }

    op final[self: Sha256, out: mut slice[u8]] {
        expr bitlen = self.total << 3;
        mut pad: array[u8, 72];
        set pad[0] = 128;
        mut padn   = 56 - self.nbuf;
        if[padn <= 0] {
            set padn += 64;
        };
        self.update[pad[0 until (padn as u64)]];
        mut lenb: array[u8, 8];
        bits::put_be64[lenb[..], 0, bitlen];
        self.update[lenb[..]];
        mut w: array[u8, 32];
        over[i = 0 until 8] {
            bits::put_be32[w[..], (i as i64) * 4, self.h[i]];
        };
        over[i = 0 until (self.out as u64)] {
            set out[i] = w[i];
        };
        self.reset[];
    }
}

func sha256_new[] return[Sha256] {
    mut s = Sha256[nbuf = 0, total = 0, out = 32];
    s.reset[];
    return s;
}

func sha224_new[] return[Sha256] {
    mut s = Sha256[nbuf = 0, total = 0, out = 28];
    s.reset[];
    return s;
}

// one 64-byte block of b at off into h
func block256[h: mut slice[u32], b: slice[u8], off: i64] {
    mut w: array[u32, 64];
    over[t = 0 until 16] {
        set w[t] = bits::be32[b, off + (t as i64) * 4];
    };
    over[t = 16 until 64] {
        expr x   = w[t - 15];
        expr y   = w[t - 2];
        expr s0  = bits::rotr32[x, 7] ^^ bits::rotr32[x, 18] ^^ (x >> 3);
        expr s1  = bits::rotr32[y, 17] ^^ bits::rotr32[y, 19] ^^ (y >> 10);
        set w[t] = w[t - 16] +% s0 +% w[t - 7] +% s1;
    };
    mut a  = h[0];
    mut bb = h[1];
    mut c  = h[2];
    mut d  = h[3];
    mut e  = h[4];
    mut f  = h[5];
    mut g  = h[6];
    mut hh = h[7];
    over[t = 0 until 64] {
        expr s1  = bits::rotr32[e, 6] ^^ bits::rotr32[e, 11] ^^ bits::rotr32[e, 25];
        expr ch  = (e & f) ^^ ((~e) & g);
        expr t1  = hh +% s1 +% ch +% K256[t] +% w[t];
        expr s0  = bits::rotr32[a, 2] ^^ bits::rotr32[a, 13] ^^ bits::rotr32[a, 22];
        expr maj = (a & bb) ^^ (a & c) ^^ (bb & c);
        expr t2  = s0 +% maj;
        set hh   = g;
        set g    = f;
        set f    = e;
        set e    = d +% t1;
        set d    = c;
        set c    = bb;
        set bb   = a;
        set a    = t1 +% t2;
    };
    set h[0] = h[0] +% a;
    set h[1] = h[1] +% bb;
    set h[2] = h[2] +% c;
    set h[3] = h[3] +% d;
    set h[4] = h[4] +% e;
    set h[5] = h[5] +% f;
    set h[6] = h[6] +% g;
    set h[7] = h[7] +% hh;
}

// ---- SHA-384 / SHA-512 / SHA-512/256 -------------------------------------------------------------------------------

store Sha512 {
    mut h:     array[u64, 8];
    mut buf:   array[u8, 128];
    mut nbuf:  i64;
    mut total: u64; // bytes; messages past 2^61 bytes are out of scope
    mut out:   i64; // 32, 48 or 64

    op reset[self: Sha512] {
        over[i = 0 until 8] {
            if[self.out == 48] {
                set self.h[i] = IV384[i];
            } elif[self.out == 32] {
                set self.h[i] = IV512_256[i];
            } else {
                set self.h[i] = IV512[i];
            };
        };
        set self.nbuf  = 0;
        set self.total = 0;
    }

    op digest_len[self: Sha512] return[i64] {
        return self.out;
    }

    op update[self: Sha512, data: slice[u8]] {
        expr n         = data.len as i64;
        set self.total = self.total +% (n as u64);
        mut i: i64     = 0;
        if[self.nbuf > 0] {
            limit[i < n && self.nbuf < 128][i += 1] {
                set self.buf[self.nbuf] = data[i];
                set self.nbuf += 1;
            };
            if[self.nbuf < 128] {
                return;
            };
            block512[self.h[..], self.buf[..], 0];
            set self.nbuf = 0;
        };
        limit[i + 128 <= n][i += 128] {
            block512[self.h[..], data, i];
        };
        limit[i < n][i += 1] {
            set self.buf[self.nbuf] = data[i];
            set self.nbuf += 1;
        };
    }

    op final[self: Sha512, out: mut slice[u8]] {
        expr bitlen = self.total << 3;
        expr hibits = self.total >> 61;
        mut pad: array[u8, 144];
        set pad[0] = 128;
        mut padn   = 112 - self.nbuf;
        if[padn <= 0] {
            set padn += 128;
        };
        self.update[pad[0 until (padn as u64)]];
        mut lenb: array[u8, 16];
        bits::put_be64[lenb[..], 0, hibits];
        bits::put_be64[lenb[..], 8, bitlen];
        self.update[lenb[..]];
        mut w: array[u8, 64];
        over[i = 0 until 8] {
            bits::put_be64[w[..], (i as i64) * 8, self.h[i]];
        };
        over[i = 0 until (self.out as u64)] {
            set out[i] = w[i];
        };
        self.reset[];
    }
}

func sha512_new[] return[Sha512] {
    mut s = Sha512[nbuf = 0, total = 0, out = 64];
    s.reset[];
    return s;
}

func sha384_new[] return[Sha512] {
    mut s = Sha512[nbuf = 0, total = 0, out = 48];
    s.reset[];
    return s;
}

func sha512_256_new[] return[Sha512] {
    mut s = Sha512[nbuf = 0, total = 0, out = 32];
    s.reset[];
    return s;
}

func block512[h: mut slice[u64], b: slice[u8], off: i64] {
    mut w: array[u64, 80];
    over[t = 0 until 16] {
        set w[t] = bits::be64[b, off + (t as i64) * 8];
    };
    over[t = 16 until 80] {
        expr x   = w[t - 15];
        expr y   = w[t - 2];
        expr s0  = bits::rotr64[x, 1] ^^ bits::rotr64[x, 8] ^^ (x >> 7);
        expr s1  = bits::rotr64[y, 19] ^^ bits::rotr64[y, 61] ^^ (y >> 6);
        set w[t] = w[t - 16] +% s0 +% w[t - 7] +% s1;
    };
    mut a  = h[0];
    mut bb = h[1];
    mut c  = h[2];
    mut d  = h[3];
    mut e  = h[4];
    mut f  = h[5];
    mut g  = h[6];
    mut hh = h[7];
    over[t = 0 until 80] {
        expr s1  = bits::rotr64[e, 14] ^^ bits::rotr64[e, 18] ^^ bits::rotr64[e, 41];
        expr ch  = (e & f) ^^ ((~e) & g);
        expr t1  = hh +% s1 +% ch +% K512[t] +% w[t];
        expr s0  = bits::rotr64[a, 28] ^^ bits::rotr64[a, 34] ^^ bits::rotr64[a, 39];
        expr maj = (a & bb) ^^ (a & c) ^^ (bb & c);
        expr t2  = s0 +% maj;
        set hh   = g;
        set g    = f;
        set f    = e;
        set e    = d +% t1;
        set d    = c;
        set c    = bb;
        set bb   = a;
        set a    = t1 +% t2;
    };
    set h[0] = h[0] +% a;
    set h[1] = h[1] +% bb;
    set h[2] = h[2] +% c;
    set h[3] = h[3] +% d;
    set h[4] = h[4] +% e;
    set h[5] = h[5] +% f;
    set h[6] = h[6] +% g;
    set h[7] = h[7] +% hh;
}

// ---- one-shot ------------------------------------------------------------------------------------------------------

func sha224[data: slice[u8], out: mut slice[u8]] {
    mut s = sha224_new[];
    s.update[data];
    s.final[out];
}

func sha256[data: slice[u8], out: mut slice[u8]] {
    mut s = sha256_new[];
    s.update[data];
    s.final[out];
}

func sha384[data: slice[u8], out: mut slice[u8]] {
    mut s = sha384_new[];
    s.update[data];
    s.final[out];
}

func sha512[data: slice[u8], out: mut slice[u8]] {
    mut s = sha512_new[];
    s.update[data];
    s.final[out];
}

func sha512_256[data: slice[u8], out: mut slice[u8]] {
    mut s = sha512_256_new[];
    s.update[data];
    s.final[out];
}
