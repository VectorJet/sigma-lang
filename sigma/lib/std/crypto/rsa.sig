/*
 * std/crypto/rsa — RSA public-key import and SHA-256 signature verification.
 *
 * Supported encodings:
 *   - PKCS #1 RSAPublicKey DER ("RSA PUBLIC KEY")
 *   - SubjectPublicKeyInfo DER ("PUBLIC KEY", rsaEncryption)
 *   - PEM armour for either of those structures
 *
 * Supported signatures:
 *   - RSASSA-PKCS1-v1_5 with SHA-256, SHA-384 or SHA-512 (RFC 8017)
 *   - RSASSA-PSS with SHA-256/384/512, MGF1 over any of those and a
 *     caller-selected salt length
 *
 * RSA is verification-only here. Keys from 2048 through 4096 bits are
 * accepted. The private-key operations needed for signing are deliberately
 * not exposed. Modular exponentiation uses fixed-size 16-bit limbs and
 * Montgomery reduction; the key, signature and message are caller-owned.
 */

mode[functional];

use[std::crypto::error];
use[std::crypto::der];
use[std::crypto::pem];
use[std::crypto::sha2];
use[std::crypto::hash];
use[std::crypto::bits];
use[std::crypto::ct];
use[std::core::strings];

const MAX_BYTES: i64 = 512;
const LIMB_MASK: i64 = 4294967295; // base 2^32: a limb product fits u64

expr RSA_ENCRYPTION_OID: array[u8, 9] = [
    0x2a,
    0x86,
    0x48,
    0x86,
    0xf7,
    0x0d,
    0x01,
    0x01,
    0x01,
];

expr SHA256_DIGEST_INFO: array[u8, 19] = [
    0x30,
    0x31,
    0x30,
    0x0d,
    0x06,
    0x09,
    0x60,
    0x86,
    0x48,
    0x01,
    0x65,
    0x03,
    0x04,
    0x02,
    0x01,
    0x05,
    0x00,
    0x04,
    0x20,
];

store PublicKey {
    mut modulus:     array[u8, 512]; // unsigned, big-endian, no DER sign byte
    mut modulus_len: i64;
    mut exponent:    i64;
}

func public_key[] return[PublicKey] {
    return PublicKey[modulus_len = 0, exponent = 0];
}

// Decode a canonical, positive DER INTEGER used for n or e. The returned
// view excludes the optional sign-protection byte.
private store IntegerView {
    mut start: i64;
    mut len:   i64;
}

private func positive_integer[der_bytes: noescape slice[u8], at: i64] return[IntegerView!error::CryptoError] {
    mut t = der::tlv[];
    der::expect[der_bytes, at, 0x02, t]?;
    if[t.len < 1 || (der_bytes[t.start] & 0x80) != 0] {
        return Err[error::CryptoError.Malformed];
    };
    mut s = t.start;
    mut n = t.len;
    if[der_bytes[s] == 0] {
        if[n < 2 || (der_bytes[s + 1] & 0x80) == 0] {
            return Err[error::CryptoError.Malformed];
        };
        set s += 1;
        set n -= 1;
    };
    return Ok[IntegerView[start = s, len = n]];
}

// RSAPublicKey ::= SEQUENCE { modulus INTEGER, publicExponent INTEGER }.
// Writes n and e into caller-owned buffers and returns the modulus length.
func pkcs1_public_key_decode[
    der_bytes: noescape slice[u8],
    modulus: mut slice[u8],
    exponent: mut slice[i64],
] return[i64!error::CryptoError] {
    mut root = der::tlv[];
    der::expect[der_bytes, 0, 0x30, root]?;
    if[root.next != (der_bytes.len as i64)] {
        return Err[error::CryptoError.Malformed];
    };
    expr nv = positive_integer[der_bytes, root.start]?;
    mut nt  = der::tlv[];
    der::expect[der_bytes, root.start, 0x02, nt]?;
    expr ev = positive_integer[der_bytes, nt.next]?;
    mut et  = der::tlv[];
    der::expect[der_bytes, nt.next, 0x02, et]?;
    if[et.next != root.next || nv.start + nv.len != nt.next || ev.start + ev.len != et.next] {
        return Err[error::CryptoError.Malformed];
    };
    if[nv.len < 256 || nv.len > MAX_BYTES || der_bytes[nv.start] < 0x80 ||
        (der_bytes[nv.start + nv.len - 1] & 1) == 0] {
        return Err[error::CryptoError.WeakKey];
    };
    if[ev.len < 1 || ev.len > 4] {
        return Err[error::CryptoError.Malformed];
    };
    if[(modulus.len as i64) < nv.len || exponent.len < 1] {
        return Err[error::CryptoError.BufferTooSmall];
    };
    mut e: i64 = 0;
    over[i = 0 until (ev.len as u64)] {
        set e = (e << 8) | (der_bytes[(ev.start as u64) + i] as i64);
    };
    if[e < 3 || e > 2147483647 || (e & 1) == 0] {
        return Err[error::CryptoError.WeakKey];
    };
    over[i = 0 until (nv.len as u64)] {
        set modulus[i] = der_bytes[(nv.start as u64) + i];
    };
    set exponent[0] = e;
    return Ok[nv.len];
}

// SubjectPublicKeyInfo with rsaEncryption and absent or NULL parameters.
func spki_public_key_decode[
    der_bytes: noescape slice[u8],
    modulus: mut slice[u8],
    exponent: mut slice[i64],
] return[i64!error::CryptoError] {
    mut root = der::tlv[];
    der::expect[der_bytes, 0, 0x30, root]?;
    if[root.next != (der_bytes.len as i64)] {
        return Err[error::CryptoError.Malformed];
    };
    mut alg = der::tlv[];
    der::expect[der_bytes, root.start, 0x30, alg]?;
    mut oid = der::tlv[];
    der::expect[der_bytes, alg.start, 0x06, oid]?;
    if[oid.len != 9 || !ct::eq[der_bytes[(oid.start as u64) until (oid.next as u64)], RSA_ENCRYPTION_OID[..]]] {
        return Err[error::CryptoError.Malformed];
    };
    if[oid.next != alg.next] {
        mut null_tlv = der::tlv[];
        der::expect[der_bytes, oid.next, 0x05, null_tlv]?;
        if[null_tlv.len != 0 || null_tlv.next != alg.next] {
            return Err[error::CryptoError.Malformed];
        };
    };
    mut bs = der::tlv[];
    der::expect[der_bytes, alg.next, 0x03, bs]?;
    if[bs.next != root.next || bs.len < 2 || der_bytes[bs.start] != 0] {
        return Err[error::CryptoError.Malformed];
    };
    return pkcs1_public_key_decode[
        der_bytes[((bs.start + 1) as u64) until (bs.next as u64)],
        modulus,
        exponent,
    ];
}

// Inspect the first child to accept either PKCS #1 or SPKI DER.
func public_key_from_der[
    der_bytes: noescape slice[u8],
    modulus: mut slice[u8],
    exponent: mut slice[i64],
] return[i64!error::CryptoError] {
    mut root = der::tlv[];
    der::expect[der_bytes, 0, 0x30, root]?;
    mut child = der::tlv[];
    der::read[der_bytes, root.start, child]?;
    if[child.tag == 0x30] {
        return spki_public_key_decode[der_bytes, modulus, exponent];
    };
    return pkcs1_public_key_decode[der_bytes, modulus, exponent];
}

// Decode the first PUBLIC KEY or RSA PUBLIC KEY block from PEM. `scratch`
// holds the decoded DER temporarily; key material is copied to `modulus`.
func public_key_from_pem[
    text: str,
    scratch: mut slice[u8],
    modulus: mut slice[u8],
    exponent: mut slice[i64],
] return[i64!error::CryptoError] {
    mut block  = pem::block[];
    expr n     = pem::decode[text, scratch, block]?;
    expr t     = text as slice[u8];
    expr label = t[(block.label_at as u64) until ((block.label_at + block.label_len) as u64)] as str;
    if[strings::equal[label, "PUBLIC KEY"]] {
        return spki_public_key_decode[scratch[0 until (n as u64)], modulus, exponent];
    };
    if[strings::equal[label, "RSA PUBLIC KEY"]] {
        return pkcs1_public_key_decode[scratch[0 until (n as u64)], modulus, exponent];
    };
    return Err[error::CryptoError.Malformed];
}

// Compare little-endian base-2^16 integers.
private func words_cmp[a: slice[i64], b: slice[i64], n: i64] return[i64] {
    mut i = n - 1;
    limit[i >= 0][i -= 1] {
        if[a[i] != b[i]] {
            if[a[i] < b[i]] { return 0 - 1; };
            return 1;
        };
    };
    return 0;
}

private func words_copy[src: slice[i64], dst: mut slice[i64], n: i64] {
    over[i = 0 until (n as u64)] {
        set dst[i] = src[i];
    };
}

// Return -N[0]^-1 modulo 2^32 (N is odd): Newton's step doubles the bits
private func montgomery_inverse[n0: i64] return[i64] {
    mut x: u64 = 1;
    expr nu    = n0 as u64;
    over[i = 0 until 5] {
        set x = (x *% (2 -% nu *% x)) & 4294967295;
    };
    return ((0 -% x) & 4294967295) as i64;
}

// x <- 2*x modulo N. x is initially in [0,N); the extended carry is
// included in the one conditional subtraction.
private func double_mod[x: mut slice[i64], modulus: slice[i64], n: i64] {
    mut carry: i64 = 0;
    over[i = 0 until (n as u64)] {
        expr v    = x[i] * 2 + carry;
        set x[i]  = v & LIMB_MASK;
        set carry = v >> 32;
    };
    mut subtract = carry != 0;
    if[!subtract] {
        set subtract = words_cmp[x, modulus, n] >= 0;
    };
    if[subtract] {
        mut borrow: i64 = 0;
        over[i = 0 until (n as u64)] {
            mut v      = x[i] - modulus[i] - borrow;
            set borrow = 0;
            if[v < 0] {
                set v += 4294967296;
                set borrow = 1;
            };
            set x[i] = v;
        };
        set carry -= borrow;
    };
}

// Subtract modulus from x when the extended n+1-limb value is >= N.
// Returns the resulting high limb (zero for a canonical reduced result).
private func reduce_once[x: mut slice[i64], modulus: slice[i64], n: i64, hi: i64] return[i64] {
    mut subtract = hi != 0;
    if[!subtract] {
        set subtract = words_cmp[x, modulus, n] >= 0;
    };
    if[!subtract] {
        return hi;
    };
    mut borrow: i64 = 0;
    over[i = 0 until (n as u64)] {
        mut v      = x[i] - modulus[i] - borrow;
        set borrow = 0;
        if[v < 0] {
            set v += 4294967296;
            set borrow = 1;
        };
        set x[i] = v;
    };
    return hi - borrow;
}

// CIOS-style Montgomery product using a 2n+2-limb temporary. Base 2^32:
// each multiply-accumulate fits u64, no 128-bit integer arithmetic needed.
private func montgomery_mul[
    a: slice[i64],
    b: slice[i64],
    modulus: slice[i64],
    n: i64,
    inverse: i64,
    out: mut slice[i64],
] {
    mut t: array[i64, 514];
    over[i = 0 until ((2 * n + 2) as u64)] {
        set t[i] = 0;
    };
    mut i: i64 = 0;
    limit[i < n][i += 1] {
        mut carry: i64 = 0;
        mut j: i64     = 0;
        expr ai        = a[i] as[truncate, u64];
        limit[j < n][j += 1] {
            expr k = i + j;
            // < 2^32 + (2^32 - 1)^2 + 2^32: fits u64
            expr v    = (t[k] as[truncate, u64]) + ai * (b[j] as[truncate, u64]) + (carry as[truncate, u64]);
            set t[k]  = (v & 4294967295) as i64;
            set carry = (v >> 32) as i64;
        };
        mut k = i + n;
        limit[carry != 0 && k < 2 * n + 2][k += 1] {
            expr v    = t[k] + carry;
            set t[k]  = v & LIMB_MASK;
            set carry = v >> 32;
        };
    };
    set i = 0;
    limit[i < n][i += 1] {
        expr m         = ((t[i] as[truncate, u64]) *% (inverse as[truncate, u64])) & 4294967295;
        mut carry: i64 = 0;
        mut j: i64     = 0;
        limit[j < n][j += 1] {
            expr k    = i + j;
            expr v    = (t[k] as[truncate, u64]) + m * (modulus[j] as[truncate, u64]) + (carry as[truncate, u64]);
            set t[k]  = (v & 4294967295) as i64;
            set carry = (v >> 32) as i64;
        };
        mut k = i + n;
        limit[carry != 0 && k < 2 * n + 2][k += 1] {
            expr v    = t[k] + carry;
            set t[k]  = v & LIMB_MASK;
            set carry = v >> 32;
        };
    };
    over[i = 0 until (n as u64)] {
        set out[i] = t[n + (i as i64)];
    };
    expr hi = t[2 * n];
    reduce_once[out, modulus, n, hi];
}

private func montgomery_one[modulus: slice[i64], n: i64, out: mut slice[i64]] {
    over[i = 0 until (n as u64)] {
        set out[i] = 0;
    };
    set out[0] = 1;
    mut i: i64 = 0;
    limit[i < 32 * n][i += 1] {
        double_mod[out, modulus, n];
    };
}

// Verify a raw RSA signature representative and return its fixed-width
// encoded message. Invalid signature representatives return false.
private func recover_em[
    key: PublicKey,
    signature: slice[u8],
    em: mut slice[u8],
] return[bool] {
    expr k = key.modulus_len;
    if[k < 256 || k > MAX_BYTES || (signature.len as i64) != k || (em.len as i64) < k ||
        key.exponent < 3 || key.exponent > 2147483647 || (key.exponent & 1) == 0 ||
        key.modulus[0] < 0x80 || (key.modulus[k - 1] & 1) == 0] {
        return false;
    };
    expr n = (k + 3) / 4;
    mut modulus: array[i64, 256];
    mut sig: array[i64, 256];
    mut one: array[i64, 256];
    mut r2: array[i64, 256];
    mut base: array[i64, 256];
    mut result: array[i64, 256];
    mut temp: array[i64, 256];
    mut normal: array[i64, 256];
    // four bytes a limb, least significant first (the byte strings are big-endian)
    over[i = 0 until (n as u64)] {
        mut mv: i64 = 0;
        mut sv: i64 = 0;
        over[b = 0 until 4] {
            expr off = k - 1 - (i as i64) * 4 - (b as i64);
            if[off >= 0] {
                set mv |= (key.modulus[off] as i64) << ((b as i64) * 8);
                set sv |= (signature[off] as i64) << ((b as i64) * 8);
            };
        };
        set modulus[i] = mv;
        set sig[i]     = sv;
    };
    if[(modulus[0] & 1) == 0 || words_cmp[sig[..], modulus[..], n] >= 0] {
        return false;
    };
    expr inverse = montgomery_inverse[modulus[0]];
    montgomery_one[modulus[..], n, one[..]];
    words_copy[one[..], r2[..], n];
    mut i: i64 = 0;
    limit[i < 32 * n][i += 1] {
        double_mod[r2[..], modulus[..], n];
    };
    montgomery_mul[sig[..], r2[..], modulus[..], n, inverse, base[..]];
    words_copy[one[..], result[..], n];
    mut exponent = key.exponent;
    limit[exponent > 0][exponent >>= 1] {
        if[(exponent & 1) != 0] {
            montgomery_mul[result[..], base[..], modulus[..], n, inverse, temp[..]];
            words_copy[temp[..], result[..], n];
        };
        if[exponent > 1] {
            montgomery_mul[base[..], base[..], modulus[..], n, inverse, temp[..]];
            words_copy[temp[..], base[..], n];
        };
    };
    over[i = 0 until (n as u64)] {
        set normal[i] = 0;
    };
    set normal[0] = 1;
    montgomery_mul[result[..], normal[..], modulus[..], n, inverse, temp[..]];
    words_copy[temp[..], normal[..], n];
    over[i = 0 until (k as u64)] {
        set em[i] = 0;
    };
    over[i = 0 until (k as u64)] {
        expr from_right    = k - 1 - (i as i64);
        expr word          = normal[(i as i64) / 4];
        set em[from_right] = ((word >> (((i as i64) & 3) * 8)) & 255) as u8;
    };
    return true;
}

// RSASSA-PKCS1-v1_5 with SHA-256. A malformed or mismatched signature is
// false; invalid imported key encodings are rejected by the import routines.
func verify_pkcs1_v15_sha256[
    key: PublicKey,
    message: slice[u8],
    signature: slice[u8],
] return[bool] {
    expr k = key.modulus_len;
    if[k < 62 || k > MAX_BYTES] {
        return false;
    };
    mut em: array[u8, 512];
    if[!recover_em[key, signature, em[..]]] {
        return false;
    };
    mut digest: array[u8, 32];
    sha2::sha256[message, digest[..]];
    expr separator = k - 52;
    mut ok         = em[0] == 0 && em[1] == 1 && em[separator] == 0;
    over[i = 2 until (separator as u64)] {
        if[em[i] != 0xff] {
            set ok = false;
        };
    };
    expr t = separator + 1;
    over[i = 0 until 19] {
        if[em[t + (i as i64)] != SHA256_DIGEST_INFO[i]] {
            set ok = false;
        };
    };
    if[!ct::eq[em[((t + 19) as u64) until ((t + 51) as u64)], digest[..]]] {
        set ok = false;
    };
    return ok;
}

// MGF1 with SHA-256 (RFC 8017 §B.2.1).
private func mgf1_sha256[seed: slice[u8], mask: mut slice[u8]] {
    mut at: i64      = 0;
    mut counter: u32 = 0;
    limit[at < (mask.len as i64)] {
        mut c: array[u8, 4];
        bits::put_be32[c[..], 0, counter];
        mut h = sha2::sha256_new[];
        h.update[seed];
        h.update[c[..]];
        mut digest: array[u8, 32];
        h.final[digest[..]];
        mut take = (mask.len as i64) - at;
        if[take > 32] {
            set take = 32;
        };
        over[i = 0 until (take as u64)] {
            set mask[(at as u64) + i] = digest[i];
        };
        set at += take;
        set counter += 1;
    };
}

// RSASSA-PSS with SHA-256, MGF1-SHA-256 and an exact salt length. For the
// TLS rsa_pss_rsae_sha256 signature scheme use salt_len = 32.
func verify_pss_sha256[
    key: PublicKey,
    message: slice[u8],
    signature: slice[u8],
    salt_len: i64,
] return[bool] {
    expr k = key.modulus_len;
    if[k < 66 || k > MAX_BYTES || salt_len < 0 || salt_len > k - 34] {
        return false;
    };
    mut em: array[u8, 512];
    if[!recover_em[key, signature, em[..]]] {
        return false;
    };
    expr db_len = k - 33;
    if[em[k - 1] != 0xbc || (em[0] & 0x80) != 0] {
        return false;
    };
    mut mhash: array[u8, 32];
    sha2::sha256[message, mhash[..]];
    mut mask: array[u8, 479];
    mgf1_sha256[em[db_len until (db_len + 32)], mask[0 until (db_len as u64)]];
    mut db: array[u8, 479];
    over[i = 0 until (db_len as u64)] {
        set db[i] = em[i] ^^ mask[i];
    };
    set db[0]      = db[0] & 0x7f;
    expr delimiter = db_len - salt_len - 1;
    mut ok         = db[delimiter] == 1;
    over[i = 0 until (delimiter as u64)] {
        if[db[i] != 0] {
            set ok = false;
        };
    };
    mut h = sha2::sha256_new[];
    mut zeros: array[u8, 8];
    h.update[zeros[..]];
    h.update[mhash[..]];
    h.update[db[((delimiter + 1) as u64) until (db_len as u64)]];
    mut expected: array[u8, 32];
    h.final[expected[..]];
    if[!ct::eq[expected[..], em[(db_len as u64) until ((db_len + 32) as u64)]]] {
        set ok = false;
    };
    return ok;
}

// The DER DigestInfo prefix for a PKCS #1 v1.5 hash; all three are 19 bytes
// and differ only in the OID's last arc and the digest length.
private func digest_info_prefix[alg: hash::Algorithm, out: mut slice[u8]] return[bool] {
    over[i = 0 until 19] { set out[i] = SHA256_DIGEST_INFO[i]; };
    if[alg == hash::Algorithm.Sha256] { return true; };
    if[alg == hash::Algorithm.Sha384] {
        set out[1]  = 0x41;
        set out[14] = 0x02;
        set out[18] = 0x30;
        return true;
    };
    if[alg == hash::Algorithm.Sha512] {
        set out[1]  = 0x51;
        set out[14] = 0x03;
        set out[18] = 0x40;
        return true;
    };
    return false;
}

private func supported_hash[alg: hash::Algorithm] return[bool] {
    return alg == hash::Algorithm.Sha256 || alg == hash::Algorithm.Sha384 ||
        alg == hash::Algorithm.Sha512;
}

// RSASSA-PKCS1-v1_5 with SHA-256, SHA-384 or SHA-512.
func verify_pkcs1_v15[
    alg: hash::Algorithm,
    key: PublicKey,
    message: slice[u8],
    signature: slice[u8],
] return[bool] {
    if[!supported_hash[alg]] { return false; };
    expr hlen = hash::digest_len[alg];
    expr k    = key.modulus_len;
    if[k < 19 + hlen + 11 || k > MAX_BYTES] { return false; };
    mut em: array[u8, 512];
    if[!recover_em[key, signature, em[..]]] { return false; };
    mut digest: array[u8, 64];
    hash::digest[alg, message, digest[0 until (hlen as u64)]];
    mut prefix: array[u8, 19];
    digest_info_prefix[alg, prefix[..]];
    expr separator = k - 20 - hlen;
    mut ok         = em[0] == 0 && em[1] == 1 && em[separator] == 0;
    over[i = 2 until (separator as u64)] {
        if[em[i] != 0xff] { set ok = false; };
    };
    expr t = separator + 1;
    over[i = 0 until 19] {
        if[em[t + (i as i64)] != prefix[i]] { set ok = false; };
    };
    if[!ct::eq[em[((t + 19) as u64) until ((t + 19 + hlen) as u64)], digest[0 until (hlen as u64)]]] {
        set ok = false;
    };
    return ok;
}

// MGF1 over a SHA-2 hash (RFC 8017 §B.2.1).
private func mgf1[alg: hash::Algorithm, seed: slice[u8], mask: mut slice[u8]] {
    expr hlen        = hash::digest_len[alg];
    mut at: i64      = 0;
    mut counter: u32 = 0;
    limit[at < (mask.len as i64)] {
        mut c: array[u8, 4];
        bits::put_be32[c[..], 0, counter];
        mut h = hash::new[alg];
        h.update[seed];
        h.update[c[..]];
        mut digest: array[u8, 64];
        h.final[digest[0 until (hlen as u64)]];
        mut take = (mask.len as i64) - at;
        if[take > hlen] { set take = hlen; };
        over[i = 0 until (take as u64)] {
            set mask[(at as u64) + i] = digest[i];
        };
        set at += take;
        set counter += 1;
    };
}

// RSASSA-PSS with message hash `alg`, MGF1 over `mgf_alg` and an exact salt
// length (RFC 8017 §8.1.2, EMSA-PSS-VERIFY). The modulus is a whole number
// of bytes (recover_em rejects others), so emLen = k and the top bit is clear.
func verify_pss[
    alg: hash::Algorithm,
    mgf_alg: hash::Algorithm,
    key: PublicKey,
    message: slice[u8],
    signature: slice[u8],
    salt_len: i64,
] return[bool] {
    if[!supported_hash[alg] || !supported_hash[mgf_alg]] { return false; };
    expr hlen = hash::digest_len[alg];
    expr k    = key.modulus_len;
    if[k > MAX_BYTES || salt_len < 0 || k < hlen + salt_len + 2] { return false; };
    mut em: array[u8, 512];
    if[!recover_em[key, signature, em[..]]] { return false; };
    expr db_len = k - hlen - 1;
    if[em[k - 1] != 0xbc || (em[0] & 0x80) != 0] { return false; };
    mut mhash: array[u8, 64];
    hash::digest[alg, message, mhash[0 until (hlen as u64)]];
    mut mask: array[u8, 512];
    mgf1[mgf_alg, em[db_len until (db_len + hlen)], mask[0 until (db_len as u64)]];
    mut db: array[u8, 512];
    over[i = 0 until (db_len as u64)] { set db[i] = em[i] ^^ mask[i]; };
    set db[0]      = db[0] & 0x7f;
    expr delimiter = db_len - salt_len - 1;
    mut ok         = db[delimiter] == 1;
    over[i = 0 until (delimiter as u64)] {
        if[db[i] != 0] { set ok = false; };
    };
    mut h = hash::new[alg];
    mut zeros: array[u8, 8];
    h.update[zeros[..]];
    h.update[mhash[0 until (hlen as u64)]];
    h.update[db[((delimiter + 1) as u64) until (db_len as u64)]];
    mut expected: array[u8, 64];
    h.final[expected[0 until (hlen as u64)]];
    if[!ct::eq[expected[0 until (hlen as u64)], em[(db_len as u64) until ((db_len + hlen) as u64)]]] {
        set ok = false;
    };
    return ok;
}
