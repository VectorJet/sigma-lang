/*
 * std/crypto/hash — one Hasher over every fixed-output hash in std::crypto,
 * chosen at run time by Algorithm. HMAC, HKDF, PBKDF2 and the password
 * hashers take an Algorithm, so they work with any of them.
 *
 *   mut h = hash::new[hash::Algorithm.Sha256];
 *   h.update[data];
 *   mut d: array[u8, 64];
 *   h.final[d[..]];                       // writes hash::digest_len[alg] bytes
 *
 *   hash::digest[hash::Algorithm.Blake2b512, data, d[..]];
 *
 * The algorithm modules (sha2, sha3, ...) are the fast path when the
 * algorithm is fixed at compile time.
 */

mode[functional];

use[std::crypto::md5];
use[std::crypto::sha1];
use[std::crypto::sha2];
use[std::crypto::sha3];
use[std::crypto::blake2];

store[enum] Algorithm {
    Md5;
    Sha1;
    Sha224;
    Sha256;
    Sha384;
    Sha512;
    Sha512_256;
    Sha3_224;
    Sha3_256;
    Sha3_384;
    Sha3_512;
    Blake2b256;
    Blake2b512;
    Blake2s256;
}

// the largest digest_len of any Algorithm
const MAX_DIGEST: i64 = 64;
// the largest block_len of any Algorithm (SHA3-224's rate)
const MAX_BLOCK: i64 = 144;

func digest_len[a: Algorithm] return[i64] {
    return match a {
        Md5 => 16,
        Sha1 => 20,
        Sha224 => 28,
        Sha256 => 32,
        Sha384 => 48,
        Sha512 => 64,
        Sha512_256 => 32,
        Sha3_224 => 28,
        Sha3_256 => 32,
        Sha3_384 => 48,
        Sha3_512 => 64,
        Blake2b256 => 32,
        Blake2b512 => 64,
        Blake2s256 => 32,
    };
}

// the input block size HMAC pads its key to
func block_len[a: Algorithm] return[i64] {
    return match a {
        Md5 => 64,
        Sha1 => 64,
        Sha224 => 64,
        Sha256 => 64,
        Sha384 => 128,
        Sha512 => 128,
        Sha512_256 => 128,
        Sha3_224 => 144,
        Sha3_256 => 136,
        Sha3_384 => 104,
        Sha3_512 => 72,
        Blake2b256 => 128,
        Blake2b512 => 128,
        Blake2s256 => 64,
    };
}

// the name used by PHC strings and most tools ("sha256", "sha3-256", ...)
func name[a: Algorithm] return[str] {
    return match a {
        Md5 => "md5",
        Sha1 => "sha1",
        Sha224 => "sha224",
        Sha256 => "sha256",
        Sha384 => "sha384",
        Sha512 => "sha512",
        Sha512_256 => "sha512-256",
        Sha3_224 => "sha3-224",
        Sha3_256 => "sha3-256",
        Sha3_384 => "sha3-384",
        Sha3_512 => "sha3-512",
        Blake2b256 => "blake2b-256",
        Blake2b512 => "blake2b-512",
        Blake2s256 => "blake2s-256",
    };
}

expr ALL: array[Algorithm, 14] = [
    Algorithm.Md5,
    Algorithm.Sha1,
    Algorithm.Sha224,
    Algorithm.Sha256,
    Algorithm.Sha384,
    Algorithm.Sha512,
    Algorithm.Sha512_256,
    Algorithm.Sha3_224,
    Algorithm.Sha3_256,
    Algorithm.Sha3_384,
    Algorithm.Sha3_512,
    Algorithm.Blake2b256,
    Algorithm.Blake2b512,
    Algorithm.Blake2s256,
];

// parse a name (as name[] spells it); false when unknown
func from_name[s: str, out: mut slice[Algorithm]] return[bool] {
    over[i = 0 until 14] {
        if[name[ALL[i]] == s] {
            set out[0] = ALL[i];
            return true;
        };
    };
    return false;
}

store Hasher {
    mut alg: Algorithm;
    mut m5:  md5::Md5;
    mut s1:  sha1::Sha1;
    mut s2:  sha2::Sha256;
    mut s5:  sha2::Sha512;
    mut k:   sha3::Keccak;
    mut bb:  blake2::Blake2b;
    mut bs:  blake2::Blake2s;

    op algorithm[self: Hasher] return[Algorithm] {
        return self.alg;
    }

    op digest_len[self: Hasher] return[i64] {
        return digest_len[self.alg];
    }

    op update[self: Hasher, data: slice[u8]] {
        match self.alg {
            Md5 => { self.m5.update[data]; },
            Sha1 => { self.s1.update[data]; },
            Sha224 => { self.s2.update[data]; },
            Sha256 => { self.s2.update[data]; },
            Sha384 => { self.s5.update[data]; },
            Sha512 => { self.s5.update[data]; },
            Sha512_256 => { self.s5.update[data]; },
            Blake2b256 => { self.bb.update[data]; },
            Blake2b512 => { self.bb.update[data]; },
            Blake2s256 => { self.bs.update[data]; },
            _ => { self.k.update[data]; },
        };
    }

    // write digest_len[] bytes; the hasher is reset for reuse
    op final[self: Hasher, out: mut slice[u8]] {
        match self.alg {
            Md5 => { self.m5.final[out]; },
            Sha1 => { self.s1.final[out]; },
            Sha224 => { self.s2.final[out]; },
            Sha256 => { self.s2.final[out]; },
            Sha384 => { self.s5.final[out]; },
            Sha512 => { self.s5.final[out]; },
            Sha512_256 => { self.s5.final[out]; },
            Blake2b256 => { self.bb.final[out]; },
            Blake2b512 => { self.bb.final[out]; },
            Blake2s256 => { self.bs.final[out]; },
            _ => { self.k.final[out]; },
        };
    }
}

func new[a: Algorithm] return[Hasher] {
    mut s2 = sha2::sha256_new[];
    if[a == Algorithm.Sha224] {
        set s2 = sha2::sha224_new[];
    };
    mut s5 = sha2::sha512_new[];
    if[a == Algorithm.Sha384] {
        set s5 = sha2::sha384_new[];
    } elif[a == Algorithm.Sha512_256] {
        set s5 = sha2::sha512_256_new[];
    };
    mut k = sha3::sha3_256_new[];
    if[a == Algorithm.Sha3_224] {
        set k = sha3::sha3_224_new[];
    } elif[a == Algorithm.Sha3_384] {
        set k = sha3::sha3_384_new[];
    } elif[a == Algorithm.Sha3_512] {
        set k = sha3::sha3_512_new[];
    };
    mut blen: i64 = 64;
    if[a == Algorithm.Blake2b256] {
        set blen = 32;
    };
    mut h = Hasher[
        alg = a,
        m5 = md5::md5_new[],
        s1 = sha1::sha1_new[],
        s2 = s2,
        s5 = s5,
        k = k,
        bb = blake2::blake2b_unkeyed[blen],
        bs = blake2::blake2s_unkeyed[32],
    ];
    return h;
}

func digest[a: Algorithm, data: slice[u8], out: mut slice[u8]] {
    mut h = new[a];
    h.update[data];
    h.final[out];
}
