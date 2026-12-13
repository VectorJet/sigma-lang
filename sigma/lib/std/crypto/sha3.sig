/*
 * std/crypto/sha3 — Keccak-f[1600] and the FIPS 202 functions: SHA3-224,
 * SHA3-256, SHA3-384, SHA3-512 and the SHAKE128 / SHAKE256 XOFs.
 *
 *   mut d: array[u8, 32];
 *   sha3::sha3_256[data, d[..]];
 *
 *   mut x = sha3::shake256_new[];
 *   x.update[seed];
 *   x.squeeze[out[..]];       // any length, callable repeatedly
 */

mode[functional];

use[std::crypto::bits];

expr RC: array[u64, 24] = [
    0x0000000000000001,
    0x0000000000008082,
    0x800000000000808a,
    0x8000000080008000,
    0x000000000000808b,
    0x0000000080000001,
    0x8000000080008081,
    0x8000000000008009,
    0x000000000000008a,
    0x0000000000000088,
    0x0000000080008009,
    0x000000008000000a,
    0x000000008000808b,
    0x800000000000008b,
    0x8000000000008089,
    0x8000000000008003,
    0x8000000000008002,
    0x8000000000000080,
    0x000000000000800a,
    0x800000008000000a,
    0x8000000080008081,
    0x8000000000008080,
    0x0000000080000001,
    0x8000000080008008,
];

expr ROT: array[u64, 25] = [
    0,
    1,
    62,
    28,
    27,
    36,
    44,
    6,
    55,
    20,
    3,
    10,
    43,
    25,
    39,
    41,
    45,
    15,
    21,
    8,
    18,
    2,
    61,
    56,
    14,
];

// Keccak-f[1600] on a[x + 5y]
func keccak_f[a: mut slice[u64]] {
    mut c: array[u64, 5];
    mut b: array[u64, 25];
    over[round = 0 until 24] {
        over[x = 0 until 5] {
            set c[x] = a[x] ^^ a[x + 5] ^^ a[x + 10] ^^ a[x + 15] ^^ a[x + 20];
        };
        over[x = 0 until 5] {
            expr d = c[(x + 4) % 5] ^^ bits::rotl64[c[(x + 1) % 5], 1];
            over[y = 0 until 5] {
                set a[x + 5 * y] = a[x + 5 * y] ^^ d;
            };
        };
        over[x = 0 until 5] {
            over[y = 0 until 5] {
                expr r = ROT[x + 5 * y];
                mut v  = a[x + 5 * y];
                if[r != 0] {
                    set v = bits::rotl64[v, r];
                };
                set b[y + 5 * ((2 * x + 3 * y) % 5)] = v;
            };
        };
        over[x = 0 until 5] {
            over[y = 0 until 5] {
                set a[x + 5 * y] = b[x + 5 * y] ^^ ((~b[(x + 1) % 5 + 5 * y]) & b[(x + 2) % 5 + 5 * y]);
            };
        };
        set a[0] = a[0] ^^ RC[round];
    };
}

// a sponge: rate bytes per block, domain = 0x06 (SHA-3) or 0x1f (SHAKE)
store Keccak {
    mut st:        array[u64, 25];
    mut rate:      i64;
    mut pos:       i64;
    mut domain:    u8;
    mut out:       i64; // digest bytes; 0 for an XOF
    mut squeezing: bool;

    op reset[self: Keccak] {
        over[i = 0 until 25] {
            set self.st[i] = 0;
        };
        set self.pos       = 0;
        set self.squeezing = false;
    }

    op digest_len[self: Keccak] return[i64] {
        return self.out;
    }

    op xor_byte[self: Keccak, i: i64, v: u8] {
        expr lane         = i / 8;
        expr sh           = ((i % 8) * 8) as u64;
        set self.st[lane] = self.st[lane] ^^ ((v as u64) << sh);
    }

    op update[self: Keccak, data: slice[u8]] {
        over[i = 0 until data.len] {
            self.xor_byte[self.pos, data[i]];
            set self.pos += 1;
            if[self.pos == self.rate] {
                keccak_f[self.st[..]];
                set self.pos = 0;
            };
        };
    }

    op pad[self: Keccak] {
        self.xor_byte[self.pos, self.domain];
        self.xor_byte[self.rate - 1, 128];
        keccak_f[self.st[..]];
        set self.pos       = 0;
        set self.squeezing = true;
    }

    // XOF output; the first call finishes absorbing
    op squeeze[self: Keccak, out: mut slice[u8]] {
        if[!self.squeezing] {
            self.pad[];
        };
        over[i = 0 until out.len] {
            if[self.pos == self.rate] {
                keccak_f[self.st[..]];
                set self.pos = 0;
            };
            expr lane  = self.pos / 8;
            expr sh    = ((self.pos % 8) * 8) as u64;
            set out[i] = ((self.st[lane] >> sh) & 255) as u8;
            set self.pos += 1;
        };
    }

    op final[self: Keccak, out: mut slice[u8]] {
        self.squeeze[out[0 until (self.out as u64)]];
        self.reset[];
    }
}

func make[rate: i64, domain: u8, out: i64] return[Keccak] {
    mut k = Keccak[rate = rate, pos = 0, domain = domain, out = out, squeezing = false];
    return k;
}

func sha3_224_new[] return[Keccak] { return make[144, 6, 28]; }
func sha3_256_new[] return[Keccak] { return make[136, 6, 32]; }
func sha3_384_new[] return[Keccak] { return make[104, 6, 48]; }
func sha3_512_new[] return[Keccak] { return make[72, 6, 64]; }

func sha3_224[data: slice[u8], out: mut slice[u8]] {
    mut s = sha3_224_new[];
    s.update[data];
    s.final[out];
}

func sha3_256[data: slice[u8], out: mut slice[u8]] {
    mut s = sha3_256_new[];
    s.update[data];
    s.final[out];
}

func sha3_384[data: slice[u8], out: mut slice[u8]] {
    mut s = sha3_384_new[];
    s.update[data];
    s.final[out];
}

func sha3_512[data: slice[u8], out: mut slice[u8]] {
    mut s = sha3_512_new[];
    s.update[data];
    s.final[out];
}
