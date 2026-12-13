/*
 * std/crypto/aes — the AES block cipher (FIPS 197) with 128-, 192- and
 * 256-bit keys, plus CTR mode. Use it through std::crypto::gcm or
 * std::crypto::aead; a raw block cipher is rarely what you want.
 *
 *   mut k = aes::new[key]?;            // key.len 16, 24 or 32
 *   k.encrypt[in16, out16[..]];
 *   aes::ctr[k, iv16, data, out[..]];
 *
 * Timing: this is the portable byte-sliced implementation; its S-box reads
 * are table lookups indexed by secret bytes, so a co-resident attacker who
 * can observe cache lines may learn key bits. Prefer ChaCha20-Poly1305 on
 * shared hosts until the AES-NI / ARMv8-CE paths land.
 */

mode[functional];

use[std::crypto::error];
use[std::crypto::ct];

expr SBOX: array[u8, 256] = [
    0x63,
    0x7c,
    0x77,
    0x7b,
    0xf2,
    0x6b,
    0x6f,
    0xc5,
    0x30,
    0x01,
    0x67,
    0x2b,
    0xfe,
    0xd7,
    0xab,
    0x76,
    0xca,
    0x82,
    0xc9,
    0x7d,
    0xfa,
    0x59,
    0x47,
    0xf0,
    0xad,
    0xd4,
    0xa2,
    0xaf,
    0x9c,
    0xa4,
    0x72,
    0xc0,
    0xb7,
    0xfd,
    0x93,
    0x26,
    0x36,
    0x3f,
    0xf7,
    0xcc,
    0x34,
    0xa5,
    0xe5,
    0xf1,
    0x71,
    0xd8,
    0x31,
    0x15,
    0x04,
    0xc7,
    0x23,
    0xc3,
    0x18,
    0x96,
    0x05,
    0x9a,
    0x07,
    0x12,
    0x80,
    0xe2,
    0xeb,
    0x27,
    0xb2,
    0x75,
    0x09,
    0x83,
    0x2c,
    0x1a,
    0x1b,
    0x6e,
    0x5a,
    0xa0,
    0x52,
    0x3b,
    0xd6,
    0xb3,
    0x29,
    0xe3,
    0x2f,
    0x84,
    0x53,
    0xd1,
    0x00,
    0xed,
    0x20,
    0xfc,
    0xb1,
    0x5b,
    0x6a,
    0xcb,
    0xbe,
    0x39,
    0x4a,
    0x4c,
    0x58,
    0xcf,
    0xd0,
    0xef,
    0xaa,
    0xfb,
    0x43,
    0x4d,
    0x33,
    0x85,
    0x45,
    0xf9,
    0x02,
    0x7f,
    0x50,
    0x3c,
    0x9f,
    0xa8,
    0x51,
    0xa3,
    0x40,
    0x8f,
    0x92,
    0x9d,
    0x38,
    0xf5,
    0xbc,
    0xb6,
    0xda,
    0x21,
    0x10,
    0xff,
    0xf3,
    0xd2,
    0xcd,
    0x0c,
    0x13,
    0xec,
    0x5f,
    0x97,
    0x44,
    0x17,
    0xc4,
    0xa7,
    0x7e,
    0x3d,
    0x64,
    0x5d,
    0x19,
    0x73,
    0x60,
    0x81,
    0x4f,
    0xdc,
    0x22,
    0x2a,
    0x90,
    0x88,
    0x46,
    0xee,
    0xb8,
    0x14,
    0xde,
    0x5e,
    0x0b,
    0xdb,
    0xe0,
    0x32,
    0x3a,
    0x0a,
    0x49,
    0x06,
    0x24,
    0x5c,
    0xc2,
    0xd3,
    0xac,
    0x62,
    0x91,
    0x95,
    0xe4,
    0x79,
    0xe7,
    0xc8,
    0x37,
    0x6d,
    0x8d,
    0xd5,
    0x4e,
    0xa9,
    0x6c,
    0x56,
    0xf4,
    0xea,
    0x65,
    0x7a,
    0xae,
    0x08,
    0xba,
    0x78,
    0x25,
    0x2e,
    0x1c,
    0xa6,
    0xb4,
    0xc6,
    0xe8,
    0xdd,
    0x74,
    0x1f,
    0x4b,
    0xbd,
    0x8b,
    0x8a,
    0x70,
    0x3e,
    0xb5,
    0x66,
    0x48,
    0x03,
    0xf6,
    0x0e,
    0x61,
    0x35,
    0x57,
    0xb9,
    0x86,
    0xc1,
    0x1d,
    0x9e,
    0xe1,
    0xf8,
    0x98,
    0x11,
    0x69,
    0xd9,
    0x8e,
    0x94,
    0x9b,
    0x1e,
    0x87,
    0xe9,
    0xce,
    0x55,
    0x28,
    0xdf,
    0x8c,
    0xa1,
    0x89,
    0x0d,
    0xbf,
    0xe6,
    0x42,
    0x68,
    0x41,
    0x99,
    0x2d,
    0x0f,
    0xb0,
    0x54,
    0xbb,
    0x16,
];

expr INV_SBOX: array[u8, 256] = [
    0x52,
    0x09,
    0x6a,
    0xd5,
    0x30,
    0x36,
    0xa5,
    0x38,
    0xbf,
    0x40,
    0xa3,
    0x9e,
    0x81,
    0xf3,
    0xd7,
    0xfb,
    0x7c,
    0xe3,
    0x39,
    0x82,
    0x9b,
    0x2f,
    0xff,
    0x87,
    0x34,
    0x8e,
    0x43,
    0x44,
    0xc4,
    0xde,
    0xe9,
    0xcb,
    0x54,
    0x7b,
    0x94,
    0x32,
    0xa6,
    0xc2,
    0x23,
    0x3d,
    0xee,
    0x4c,
    0x95,
    0x0b,
    0x42,
    0xfa,
    0xc3,
    0x4e,
    0x08,
    0x2e,
    0xa1,
    0x66,
    0x28,
    0xd9,
    0x24,
    0xb2,
    0x76,
    0x5b,
    0xa2,
    0x49,
    0x6d,
    0x8b,
    0xd1,
    0x25,
    0x72,
    0xf8,
    0xf6,
    0x64,
    0x86,
    0x68,
    0x98,
    0x16,
    0xd4,
    0xa4,
    0x5c,
    0xcc,
    0x5d,
    0x65,
    0xb6,
    0x92,
    0x6c,
    0x70,
    0x48,
    0x50,
    0xfd,
    0xed,
    0xb9,
    0xda,
    0x5e,
    0x15,
    0x46,
    0x57,
    0xa7,
    0x8d,
    0x9d,
    0x84,
    0x90,
    0xd8,
    0xab,
    0x00,
    0x8c,
    0xbc,
    0xd3,
    0x0a,
    0xf7,
    0xe4,
    0x58,
    0x05,
    0xb8,
    0xb3,
    0x45,
    0x06,
    0xd0,
    0x2c,
    0x1e,
    0x8f,
    0xca,
    0x3f,
    0x0f,
    0x02,
    0xc1,
    0xaf,
    0xbd,
    0x03,
    0x01,
    0x13,
    0x8a,
    0x6b,
    0x3a,
    0x91,
    0x11,
    0x41,
    0x4f,
    0x67,
    0xdc,
    0xea,
    0x97,
    0xf2,
    0xcf,
    0xce,
    0xf0,
    0xb4,
    0xe6,
    0x73,
    0x96,
    0xac,
    0x74,
    0x22,
    0xe7,
    0xad,
    0x35,
    0x85,
    0xe2,
    0xf9,
    0x37,
    0xe8,
    0x1c,
    0x75,
    0xdf,
    0x6e,
    0x47,
    0xf1,
    0x1a,
    0x71,
    0x1d,
    0x29,
    0xc5,
    0x89,
    0x6f,
    0xb7,
    0x62,
    0x0e,
    0xaa,
    0x18,
    0xbe,
    0x1b,
    0xfc,
    0x56,
    0x3e,
    0x4b,
    0xc6,
    0xd2,
    0x79,
    0x20,
    0x9a,
    0xdb,
    0xc0,
    0xfe,
    0x78,
    0xcd,
    0x5a,
    0xf4,
    0x1f,
    0xdd,
    0xa8,
    0x33,
    0x88,
    0x07,
    0xc7,
    0x31,
    0xb1,
    0x12,
    0x10,
    0x59,
    0x27,
    0x80,
    0xec,
    0x5f,
    0x60,
    0x51,
    0x7f,
    0xa9,
    0x19,
    0xb5,
    0x4a,
    0x0d,
    0x2d,
    0xe5,
    0x7a,
    0x9f,
    0x93,
    0xc9,
    0x9c,
    0xef,
    0xa0,
    0xe0,
    0x3b,
    0x4d,
    0xae,
    0x2a,
    0xf5,
    0xb0,
    0xc8,
    0xeb,
    0xbb,
    0x3c,
    0x83,
    0x53,
    0x99,
    0x61,
    0x17,
    0x2b,
    0x04,
    0x7e,
    0xba,
    0x77,
    0xd6,
    0x26,
    0xe1,
    0x69,
    0x14,
    0x63,
    0x55,
    0x21,
    0x0c,
    0x7d,
];

expr RCON: array[u8, 11] = [0x00, 0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80, 0x1b, 0x36];

func xtime[x: u8] return[u8] {
    expr hi = (x >> 7) & 1;
    return (x << 1) ^^ (hi *% 0x1b);
}

func gmul[a: u8, b: u8] return[u8] {
    mut r: u8 = 0;
    mut x     = a;
    mut y     = b;
    over[i = 0 until 8] {
        expr m = 0 -% (y & 1);
        set r  = r ^^ (x & m);
        set x  = xtime[x];
        set y  = y >> 1;
    };
    return r;
}

store Aes {
    mut rk:     array[u8, 240];
    mut rounds: i64;

    op sub_shift_mix[self: Aes, s: mut slice[u8], last: bool] {
        mut t: array[u8, 16];
        // SubBytes + ShiftRows: column c row r takes from column (c + r) % 4
        over[c = 0 until 4] {
            over[r = 0 until 4] {
                set t[c * 4 + r] = SBOX[s[((c + r) % 4) * 4 + r]];
            };
        };
        if[last] {
            over[i = 0 until 16] {
                set s[i] = t[i];
            };
            return;
        };
        over[c = 0 until 4] {
            expr a0          = t[c * 4];
            expr a1          = t[c * 4 + 1];
            expr a2          = t[c * 4 + 2];
            expr a3          = t[c * 4 + 3];
            expr all         = a0 ^^ a1 ^^ a2 ^^ a3;
            set s[c * 4]     = a0 ^^ all ^^ xtime[a0 ^^ a1];
            set s[c * 4 + 1] = a1 ^^ all ^^ xtime[a1 ^^ a2];
            set s[c * 4 + 2] = a2 ^^ all ^^ xtime[a2 ^^ a3];
            set s[c * 4 + 3] = a3 ^^ all ^^ xtime[a3 ^^ a0];
        };
    }

    op add_key[self: Aes, s: mut slice[u8], round: i64] {
        over[i = 0 until 16] {
            set s[i] = s[i] ^^ self.rk[round * 16 + (i as i64)];
        };
    }

    // one 16-byte block; src and dst may be the same buffer
    op encrypt[self: Aes, src: slice[u8], dst: mut slice[u8]] {
        mut s: array[u8, 16];
        over[i = 0 until 16] {
            set s[i] = src[i];
        };
        self.add_key[s[..], 0];
        mut r: i64 = 1;
        limit[r < self.rounds][r += 1] {
            self.sub_shift_mix[s[..], false];
            self.add_key[s[..], r];
        };
        self.sub_shift_mix[s[..], true];
        self.add_key[s[..], self.rounds];
        over[i = 0 until 16] {
            set dst[i] = s[i];
        };
    }

    op decrypt[self: Aes, src: slice[u8], dst: mut slice[u8]] {
        mut s: array[u8, 16];
        over[i = 0 until 16] {
            set s[i] = src[i];
        };
        self.add_key[s[..], self.rounds];
        mut r = self.rounds - 1;
        limit[r >= 0][r -= 1] {
            // InvShiftRows + InvSubBytes
            mut t: array[u8, 16];
            over[c = 0 until 4] {
                over[q = 0 until 4] {
                    set t[((c + q) % 4) * 4 + q] = INV_SBOX[s[c * 4 + q]];
                };
            };
            over[i = 0 until 16] {
                set s[i] = t[i];
            };
            self.add_key[s[..], r];
            if[r > 0] {
                over[c = 0 until 4] {
                    expr a0          = s[c * 4];
                    expr a1          = s[c * 4 + 1];
                    expr a2          = s[c * 4 + 2];
                    expr a3          = s[c * 4 + 3];
                    set s[c * 4]     = gmul[a0, 14] ^^ gmul[a1, 11] ^^ gmul[a2, 13] ^^ gmul[a3, 9];
                    set s[c * 4 + 1] = gmul[a0, 9] ^^ gmul[a1, 14] ^^ gmul[a2, 11] ^^ gmul[a3, 13];
                    set s[c * 4 + 2] = gmul[a0, 13] ^^ gmul[a1, 9] ^^ gmul[a2, 14] ^^ gmul[a3, 11];
                    set s[c * 4 + 3] = gmul[a0, 11] ^^ gmul[a1, 13] ^^ gmul[a2, 9] ^^ gmul[a3, 14];
                };
            };
        };
        over[i = 0 until 16] {
            set dst[i] = s[i];
        };
    }

    op wipe[self: Aes] {
        ct::zero[self.rk[..]];
    }
}

func new[key: slice[u8]] return[Aes!error::CryptoError] {
    expr nk = (key.len / 4) as i64;
    if[key.len != 16 && key.len != 24 && key.len != 32] {
        return Err[error::CryptoError.InvalidArgument];
    };
    expr rounds = nk + 6;
    mut a       = Aes[rounds = rounds];
    over[i = 0 until key.len] {
        set a.rk[i] = key[i];
    };
    expr total = 4 * (rounds + 1);
    mut i      = nk;
    limit[i < total][i += 1] {
        mut t: array[u8, 4];
        over[j = 0 until 4] {
            set t[j] = a.rk[(i - 1) * 4 + (j as i64)];
        };
        if[i % nk == 0] {
            expr t0  = t[0];
            set t[0] = SBOX[t[1]] ^^ RCON[i / nk];
            set t[1] = SBOX[t[2]];
            set t[2] = SBOX[t[3]];
            set t[3] = SBOX[t0];
        } elif[nk > 6 && i % nk == 4] {
            over[j = 0 until 4] {
                set t[j] = SBOX[t[j]];
            };
        };
        over[j = 0 until 4] {
            set a.rk[i * 4 + (j as i64)] = a.rk[(i - nk) * 4 + (j as i64)] ^^ t[j];
        };
    };
    return Ok[a];
}

// CTR mode: the 16-byte counter block iv is incremented big-endian over its
// last 4 bytes (GCM's inc32); encryption and decryption are the same
func ctr32[k: Aes, iv: slice[u8], src: slice[u8], dst: mut slice[u8]] {
    mut cb: array[u8, 16];
    over[i = 0 until 16] {
        set cb[i] = iv[i];
    };
    mut ks: array[u8, 16];
    expr n     = src.len as i64;
    mut i: i64 = 0;
    limit[i < n][i += 16] {
        k.encrypt[cb[..], ks[..]];
        mut j: i64 = 0;
        limit[j < 16 && i + j < n][j += 1] {
            set dst[i + j] = src[i + j] ^^ ks[j];
        };
        inc32[cb[..]];
    };
    ct::zero[ks[..]];
}

// CTR over buf in place (each byte is read before it is overwritten).
func ctr32_in_place[k: Aes, iv: slice[u8], buf: mut slice[u8]] {
    mut cb: array[u8, 16];
    over[i = 0 until 16] {
        set cb[i] = iv[i];
    };
    mut ks: array[u8, 16];
    expr n     = buf.len as i64;
    mut i: i64 = 0;
    limit[i < n][i += 16] {
        k.encrypt[cb[..], ks[..]];
        mut j: i64 = 0;
        limit[j < 16 && i + j < n][j += 1] {
            set buf[i + j] = buf[i + j] ^^ ks[j];
        };
        inc32[cb[..]];
    };
    ct::zero[ks[..]];
}

func inc32[cb: mut slice[u8]] {
    mut j: i64 = 15;
    limit[j >= 12][j -= 1] {
        set cb[j] = cb[j] +% 1;
        if[cb[j] != 0] {
            return;
        };
    };
}
