/*
 * std/crypto/hmac — HMAC (RFC 2104) over any hash::Algorithm.
 *
 *   mut tag: array[u8, 32];
 *   hmac::hmac[hash::Algorithm.Sha256, key, msg, tag[..]];
 *   if[!hmac::verify[hash::Algorithm.Sha256, key, msg, got]] { ... }
 *
 *   mut m = hmac::new[hash::Algorithm.Sha512, key];
 *   m.update[part1];  m.update[part2];  m.final[tag[..]];
 *
 * The keyed state is computed once; final restores it, so one Hmac can
 * tag many messages (PBKDF2 relies on this).
 */

mode[functional];

use[std::crypto::hash];
use[std::crypto::ct];

store Hmac {
    mut alg:    hash::Algorithm;
    mut inner0: hash::Hasher; // after absorbing key ^ ipad
    mut outer0: hash::Hasher; // after absorbing key ^ opad
    mut inner:  hash::Hasher;

    op digest_len[self: Hmac] return[i64] {
        return hash::digest_len[self.alg];
    }

    op update[self: Hmac, data: slice[u8]] {
        self.inner.update[data];
    }

    op final[self: Hmac, out: mut slice[u8]] {
        mut d: array[u8, 64];
        expr n = hash::digest_len[self.alg] as u64;
        self.inner.final[d[0 until n]];
        mut o = self.outer0;
        o.update[d[0 until n]];
        o.final[out[0 until n]];
        set self.inner = self.inner0;
    }

    // start a new message without finishing the current one
    op reset[self: Hmac] {
        set self.inner = self.inner0;
    }
}

func new[a: hash::Algorithm, key: slice[u8]] return[Hmac] {
    expr bl = hash::block_len[a];
    mut k: array[u8, 144];
    if[(key.len as i64) > bl] {
        hash::digest[a, key, k[..]];
    } else {
        over[i = 0 until key.len] {
            set k[i] = key[i];
        };
    };
    mut pad: array[u8, 144];
    over[i = 0 until (bl as u64)] {
        set pad[i] = k[i] ^^ 54;
    };
    mut inn = hash::new[a];
    inn.update[pad[0 until (bl as u64)]];
    over[i = 0 until (bl as u64)] {
        set pad[i] = k[i] ^^ 92;
    };
    mut out = hash::new[a];
    out.update[pad[0 until (bl as u64)]];
    ct::zero[k[..]];
    ct::zero[pad[..]];
    mut m = Hmac[alg = a, inner0 = inn, outer0 = out, inner = inn];
    return m;
}

// out gets hash::digest_len[a] bytes
func hmac[a: hash::Algorithm, key: slice[u8], data: slice[u8], out: mut slice[u8]] {
    mut m = new[a, key];
    m.update[data];
    m.final[out];
}

// recompute and compare in constant time; tag may be truncated (>= 10 bytes)
func verify[a: hash::Algorithm, key: slice[u8], data: slice[u8], tag: slice[u8]] return[bool] {
    expr n = hash::digest_len[a];
    if[(tag.len as i64) > n || tag.len < 10] {
        return false;
    };
    mut d: array[u8, 64];
    hmac[a, key, data, d[..]];
    return ct::eq[d[0 until tag.len], tag];
}
