/*
 * std/crypto/poly1305 — the Poly1305 one-time authenticator (RFC 8439).
 * The field is GF(2^130 - 5), held in Sigma's arbitrary-width unsigned
 * integers: the accumulator is a u[264], wide enough for the product of
 * two 132-bit values, and reduction folds the bits above 2^130 back in as
 * 5 * hi (no division, no secret-dependent branch).
 *
 *   mut tag: array[u8, 16];
 *   poly1305::mac[key32, msg, tag[..]];
 *
 * A key must authenticate one message only (AEADs derive it per nonce).
 */

mode[functional];

use[std::crypto::ct];

type Wide = u[264];

// little-endian bytes as a wide integer
func load[b: slice[u8]] return[Wide] {
    mut v: Wide = 0;
    mut i       = b.len;
    limit[i > 0] {
        set i -= 1;
        set v = (v << 8) | (b[i] as Wide);
    };
    return v;
}

func mask130[] return[Wide] {
    return ((1 as Wide) << 130) - 1;
}

// a value < 2^264 reduced to < 2^130 + small (two folds suffice for our inputs)
func fold[x: Wide] return[Wide] {
    expr m = mask130[];
    mut v  = (x & m) + 5 * (x >> 130);
    set v  = (v & m) + 5 * (v >> 130);
    return v;
}

store Poly1305 {
    mut r:    Wide;
    mut s:    Wide;
    mut acc:  Wide;
    mut buf:  array[u8, 16];
    mut nbuf: i64;

    op block[self: Poly1305, b: slice[u8], hibit: bool] {
        mut n = load[b];
        if[hibit] {
            set n = n | ((1 as Wide) << ((b.len * 8) as u64));
        };
        set self.acc = fold[(self.acc + n) * self.r];
    }

    op update[self: Poly1305, data: slice[u8]] {
        expr n     = data.len as i64;
        mut i: i64 = 0;
        if[self.nbuf > 0] {
            limit[i < n && self.nbuf < 16][i += 1] {
                set self.buf[self.nbuf] = data[i];
                set self.nbuf += 1;
            };
            if[self.nbuf < 16] {
                return;
            };
            self.block[self.buf[..], true];
            set self.nbuf = 0;
        };
        limit[i + 16 <= n][i += 16] {
            self.block[data[(i as u64) until ((i + 16) as u64)], true];
        };
        limit[i < n][i += 1] {
            set self.buf[self.nbuf] = data[i];
            set self.nbuf += 1;
        };
    }

    op final[self: Poly1305, out: mut slice[u8]] {
        if[self.nbuf > 0] {
            self.block[self.buf[0 until (self.nbuf as u64)], true];
        };
        // full reduction: acc < 2^131 here; subtract p when acc >= p
        mut a    = fold[self.acc];
        expr t   = a + 5;             // a - p + 2^130
        expr ge  = (t >> 130) & 1;    // 1 when a >= p
        expr sel = (0 as Wide) -% ge; // all-ones or zero
        set a    = (a & (~sel)) | ((t & mask130[]) & sel);
        set a    = a + self.s;
        over[i = 0 until 16] {
            set out[i] = ((a >> ((i * 8) as u64)) & 255) as u8;
        };
        set self.acc = 0;
        set self.r   = 0;
        set self.s   = 0;
        ct::zero[self.buf[..]];
    }
}

// a one-time key of 32 bytes: r (clamped) then s
func new[key: slice[u8]] return[Poly1305] {
    mut r = load[key[0 until 16]];
    set r = r & load_clamp[];
    mut m = Poly1305[r = r, s = load[key[16 until 32]], acc = 0, nbuf = 0];
    return m;
}

// 0x0ffffffc0ffffffc0ffffffc0fffffff
func load_clamp[] return[Wide] {
    mut c: array[u8, 16];
    over[i = 0 until 16] {
        set c[i] = 255;
    };
    set c[3]  = 15;
    set c[7]  = 15;
    set c[11] = 15;
    set c[15] = 15;
    set c[4]  = 252;
    set c[8]  = 252;
    set c[12] = 252;
    return load[c[..]];
}

func mac[key: slice[u8], msg: slice[u8], out: mut slice[u8]] {
    mut m = new[key];
    m.update[msg];
    m.final[out];
}
