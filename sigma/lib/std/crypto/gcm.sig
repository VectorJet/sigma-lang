/*
 * std/crypto/gcm — Galois/Counter Mode (NIST SP 800-38D) over AES: the
 * AES-128-GCM / AES-256-GCM AEADs TLS 1.3 needs. GHASH multiplies in
 * GF(2^128) on a u128 with a branch-free shift-and-mask loop.
 *
 *   mut g = gcm::new[key]?;                        // 16, 24 or 32-byte key
 *   expr n = g.seal[nonce12, aad, plain, out[..]]?;  // ciphertext || 16-byte tag
 *   expr m = g.open[nonce12, aad, sealed, plain[..]]?;
 *
 * Nonces of any non-zero length are accepted (12 is the fast, standard one).
 */

mode[functional];

use[std::crypto::aes];
use[std::crypto::bits];
use[std::crypto::ct];
use[std::crypto::error];

const TAG_LEN: i64 = 16;

func load128[b: slice[u8]] return[u128] {
    return ((bits::be64[b, 0] as u128) << 64) | (bits::be64[b, 8] as u128);
}

func store128[b: mut slice[u8], v: u128] {
    bits::put_be64[b, 0, (v >> 64) as u64];
    bits::put_be64[b, 8, (v & 18446744073709551615) as u64];
}

// x * y in GCM's bit-reflected GF(2^128)
func gf_mul[x: u128, y: u128] return[u128] {
    expr r: u128 = (0xe1 as u128) << 120;
    mut z: u128  = 0;
    mut v        = y;
    over[i = 0 until 128] {
        expr bit = (x >> ((127 - i) as u128)) & 1;
        set z    = z ^^ (v & (0 -% bit));
        expr lsb = v & 1;
        set v    = (v >> 1) ^^ (r & (0 -% lsb));
    };
    return z;
}

store Ghash {
    mut h: u128;
    mut y: u128;

    op absorb[self: Ghash, data: slice[u8]] {
        expr n     = data.len as i64;
        mut i: i64 = 0;
        limit[i < n][i += 16] {
            mut blk: array[u8, 16];
            mut j: i64 = 0;
            limit[j < 16 && i + j < n][j += 1] {
                set blk[j] = data[i + j];
            };
            set self.y = gf_mul[self.y ^^ load128[blk[..]], self.h];
        };
    }
}

store Gcm {
    mut k: aes::Aes;
    mut h: u128;

    op j0[self: Gcm, nonce: slice[u8], out: mut slice[u8]] {
        if[nonce.len == 12] {
            over[i = 0 until 12] {
                set out[i] = nonce[i];
            };
            set out[12] = 0;
            set out[13] = 0;
            set out[14] = 0;
            set out[15] = 1;
            return;
        };
        mut g = Ghash[h = self.h, y = 0];
        g.absorb[nonce];
        mut lens: array[u8, 16];
        bits::put_be64[lens[..], 8, (nonce.len as u64) * 8];
        g.absorb[lens[..]];
        store128[out, g.y];
    }

    op tag[self: Gcm, j0: slice[u8], aad: slice[u8], c: slice[u8], out: mut slice[u8]] {
        mut g = Ghash[h = self.h, y = 0];
        g.absorb[aad];
        g.absorb[c];
        mut lens: array[u8, 16];
        bits::put_be64[lens[..], 0, (aad.len as u64) * 8];
        bits::put_be64[lens[..], 8, (c.len as u64) * 8];
        g.absorb[lens[..]];
        mut ek: array[u8, 16];
        self.k.encrypt[j0, ek[..]];
        store128[out, g.y ^^ load128[ek[..]]];
    }

    op seal[
        self: Gcm,
        nonce: slice[u8],
        aad: slice[u8],
        plain: slice[u8],
        out: mut slice[u8],
    ] return[i64!error::CryptoError] {
        expr n = plain.len;
        if[nonce.len == 0] {
            return Err[error::CryptoError.InvalidArgument];
        };
        if[out.len < n + 16] {
            return Err[error::CryptoError.BufferTooSmall];
        };
        mut j: array[u8, 16];
        self.j0[nonce, j[..]];
        mut cb = j;
        aes::inc32[cb[..]];
        aes::ctr32[self.k, cb[..], plain, out[0 until n]];
        self.tag[j[..], aad, out[0 until n], out[n until n + 16]];
        return Ok[(n + 16) as i64];
    }

    // Seal buf[0 until n] in place; the tag goes to buf[n until n + 16].
    op seal_in_place[
        self: Gcm,
        nonce: slice[u8],
        aad: slice[u8],
        buf: mut slice[u8],
        n: i64,
    ] return[i64!error::CryptoError] {
        if[nonce.len == 0 || n < 0] {
            return Err[error::CryptoError.InvalidArgument];
        };
        if[(buf.len as i64) < n + 16] {
            return Err[error::CryptoError.BufferTooSmall];
        };
        mut j: array[u8, 16];
        self.j0[nonce, j[..]];
        mut cb = j;
        aes::inc32[cb[..]];
        aes::ctr32_in_place[self.k, cb[..], buf[0 until (n as u64)]];
        mut t: array[u8, 16];
        self.tag[j[..], aad, buf[0 until (n as u64)], t[..]];
        over[i = 0 until 16] { set buf[n + (i as i64)] = t[i]; };
        return Ok[n + 16];
    }

    op open[
        self: Gcm,
        nonce: slice[u8],
        aad: slice[u8],
        sealed: slice[u8],
        out: mut slice[u8],
    ] return[i64!error::CryptoError] {
        if[nonce.len == 0 || sealed.len < 16] {
            return Err[error::CryptoError.InvalidArgument];
        };
        expr n = sealed.len - 16;
        if[out.len < n] {
            return Err[error::CryptoError.BufferTooSmall];
        };
        mut j: array[u8, 16];
        self.j0[nonce, j[..]];
        mut t: array[u8, 16];
        self.tag[j[..], aad, sealed[0 until n], t[..]];
        if[!ct::eq[t[..], sealed[n until sealed.len]]] {
            return Err[error::CryptoError.AuthenticationFailed];
        };
        mut cb = j;
        aes::inc32[cb[..]];
        aes::ctr32[self.k, cb[..], sealed[0 until n], out[0 until n]];
        return Ok[n as i64];
    }
}

func new[key: slice[u8]] return[Gcm!error::CryptoError] {
    expr k = aes::new[key]?;
    mut z: array[u8, 16];
    mut hb: array[u8, 16];
    k.encrypt[z[..], hb[..]];
    mut g = Gcm[k = k, h = load128[hb[..]]];
    return Ok[g];
}
