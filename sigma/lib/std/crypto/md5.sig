/*
 * std/crypto/md5 — MD5 (RFC 1321). Broken for collision resistance: use it
 * only for interop (checksums, legacy protocols), never for new security.
 *
 *   mut d: array[u8, 16];
 *   md5::md5[data, d[..]];
 */

mode[functional];

use[std::crypto::bits];

expr K: array[u32, 64] = [
    0xd76aa478,
    0xe8c7b756,
    0x242070db,
    0xc1bdceee,
    0xf57c0faf,
    0x4787c62a,
    0xa8304613,
    0xfd469501,
    0x698098d8,
    0x8b44f7af,
    0xffff5bb1,
    0x895cd7be,
    0x6b901122,
    0xfd987193,
    0xa679438e,
    0x49b40821,
    0xf61e2562,
    0xc040b340,
    0x265e5a51,
    0xe9b6c7aa,
    0xd62f105d,
    0x02441453,
    0xd8a1e681,
    0xe7d3fbc8,
    0x21e1cde6,
    0xc33707d6,
    0xf4d50d87,
    0x455a14ed,
    0xa9e3e905,
    0xfcefa3f8,
    0x676f02d9,
    0x8d2a4c8a,
    0xfffa3942,
    0x8771f681,
    0x6d9d6122,
    0xfde5380c,
    0xa4beea44,
    0x4bdecfa9,
    0xf6bb4b60,
    0xbebfbc70,
    0x289b7ec6,
    0xeaa127fa,
    0xd4ef3085,
    0x04881d05,
    0xd9d4d039,
    0xe6db99e5,
    0x1fa27cf8,
    0xc4ac5665,
    0xf4292244,
    0x432aff97,
    0xab9423a7,
    0xfc93a039,
    0x655b59c3,
    0x8f0ccc92,
    0xffeff47d,
    0x85845dd1,
    0x6fa87e4f,
    0xfe2ce6e0,
    0xa3014314,
    0x4e0811a1,
    0xf7537e82,
    0xbd3af235,
    0x2ad7d2bb,
    0xeb86d391,
];

expr R: array[u32, 64] = [
    7,
    12,
    17,
    22,
    7,
    12,
    17,
    22,
    7,
    12,
    17,
    22,
    7,
    12,
    17,
    22,
    5,
    9,
    14,
    20,
    5,
    9,
    14,
    20,
    5,
    9,
    14,
    20,
    5,
    9,
    14,
    20,
    4,
    11,
    16,
    23,
    4,
    11,
    16,
    23,
    4,
    11,
    16,
    23,
    4,
    11,
    16,
    23,
    6,
    10,
    15,
    21,
    6,
    10,
    15,
    21,
    6,
    10,
    15,
    21,
    6,
    10,
    15,
    21,
];

store Md5 {
    mut h:     array[u32, 4];
    mut buf:   array[u8, 64];
    mut nbuf:  i64;
    mut total: u64;

    op reset[self: Md5] {
        set self.h[0]  = 0x67452301;
        set self.h[1]  = 0xefcdab89;
        set self.h[2]  = 0x98badcfe;
        set self.h[3]  = 0x10325476;
        set self.nbuf  = 0;
        set self.total = 0;
    }

    op digest_len[self: Md5] return[i64] {
        return 16;
    }

    op update[self: Md5, data: slice[u8]] {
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

    op final[self: Md5, out: mut slice[u8]] {
        expr bitlen = self.total << 3;
        mut pad: array[u8, 72];
        set pad[0] = 128;
        mut padn   = 56 - self.nbuf;
        if[padn <= 0] {
            set padn += 64;
        };
        self.update[pad[0 until (padn as u64)]];
        mut lenb: array[u8, 8];
        bits::put_le64[lenb[..], 0, bitlen];
        self.update[lenb[..]];
        over[i = 0 until 4] {
            bits::put_le32[out, (i as i64) * 4, self.h[i]];
        };
        self.reset[];
    }
}

func md5_new[] return[Md5] {
    mut s = Md5[nbuf = 0, total = 0];
    s.reset[];
    return s;
}

func block[h: mut slice[u32], b: slice[u8], off: i64] {
    mut m: array[u32, 16];
    over[i = 0 until 16] {
        set m[i] = bits::le32[b, off + (i as i64) * 4];
    };
    mut a  = h[0];
    mut bb = h[1];
    mut c  = h[2];
    mut d  = h[3];
    over[i = 0 until 64] {
        mut f: u32 = 0;
        mut g: i64 = 0;
        if[i < 16] {
            set f = (bb & c) | ((~bb) & d);
            set g = i;
        } elif[i < 32] {
            set f = (d & bb) | ((~d) & c);
            set g = (5 * i + 1) % 16;
        } elif[i < 48] {
            set f = bb ^^ c ^^ d;
            set g = (3 * i + 5) % 16;
        } else {
            set f = c ^^ (bb | (~d));
            set g = (7 * i) % 16;
        };
        expr t = d;
        set d  = c;
        set c  = bb;
        set bb = bb +% bits::rotl32[a +% f +% K[i] +% m[g], R[i]];
        set a  = t;
    };
    set h[0] = h[0] +% a;
    set h[1] = h[1] +% bb;
    set h[2] = h[2] +% c;
    set h[3] = h[3] +% d;
}

func md5[data: slice[u8], out: mut slice[u8]] {
    mut s = md5_new[];
    s.update[data];
    s.final[out];
}
