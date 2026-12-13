/*
 * std/crypto/sha1 — SHA-1 (FIPS 180-4). Collisions are practical: use it for
 * git object names, HMAC-SHA1 interop (TOTP) and legacy formats only.
 *
 *   mut d: array[u8, 20];
 *   sha1::sha1[data, d[..]];
 */

mode[functional];

use[std::crypto::bits];

store Sha1 {
    mut h:     array[u32, 5];
    mut buf:   array[u8, 64];
    mut nbuf:  i64;
    mut total: u64;

    op reset[self: Sha1] {
        set self.h[0]  = 0x67452301;
        set self.h[1]  = 0xefcdab89;
        set self.h[2]  = 0x98badcfe;
        set self.h[3]  = 0x10325476;
        set self.h[4]  = 0xc3d2e1f0;
        set self.nbuf  = 0;
        set self.total = 0;
    }

    op digest_len[self: Sha1] return[i64] {
        return 20;
    }

    op update[self: Sha1, data: slice[u8]] {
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
            block[self.h[..], self.buf[..], 0];
            set self.nbuf = 0;
        };
        limit[i + 64 <= n][i += 64] {
            block[self.h[..], data, i];
        };
        limit[i < n][i += 1] {
            set self.buf[self.nbuf] = data[i];
            set self.nbuf += 1;
        };
    }

    op final[self: Sha1, out: mut slice[u8]] {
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
        over[i = 0 until 5] {
            bits::put_be32[out, (i as i64) * 4, self.h[i]];
        };
        self.reset[];
    }
}

func sha1_new[] return[Sha1] {
    mut s = Sha1[nbuf = 0, total = 0];
    s.reset[];
    return s;
}

func block[h: mut slice[u32], b: slice[u8], off: i64] {
    mut w: array[u32, 80];
    over[t = 0 until 16] {
        set w[t] = bits::be32[b, off + (t as i64) * 4];
    };
    over[t = 16 until 80] {
        set w[t] = bits::rotl32[w[t - 3] ^^ w[t - 8] ^^ w[t - 14] ^^ w[t - 16], 1];
    };
    mut a  = h[0];
    mut bb = h[1];
    mut c  = h[2];
    mut d  = h[3];
    mut e  = h[4];
    over[t = 0 until 80] {
        mut f: u32 = 0;
        mut k: u32 = 0;
        if[t < 20] {
            set f = (bb & c) | ((~bb) & d);
            set k = 0x5a827999;
        } elif[t < 40] {
            set f = bb ^^ c ^^ d;
            set k = 0x6ed9eba1;
        } elif[t < 60] {
            set f = (bb & c) | (bb & d) | (c & d);
            set k = 0x8f1bbcdc;
        } else {
            set f = bb ^^ c ^^ d;
            set k = 0xca62c1d6;
        };
        expr tmp = bits::rotl32[a, 5] +% f +% e +% k +% w[t];
        set e    = d;
        set d    = c;
        set c    = bits::rotl32[bb, 30];
        set bb   = a;
        set a    = tmp;
    };
    set h[0] = h[0] +% a;
    set h[1] = h[1] +% bb;
    set h[2] = h[2] +% c;
    set h[3] = h[3] +% d;
    set h[4] = h[4] +% e;
}

func sha1[data: slice[u8], out: mut slice[u8]] {
    mut s = sha1_new[];
    s.update[data];
    s.final[out];
}
