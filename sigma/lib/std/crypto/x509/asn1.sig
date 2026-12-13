/*
 * std/crypto/x509/asn1 — DER helpers and AlgorithmIdentifier parsing.
 */

mode[functional];

use[std::crypto::der];
use[std::crypto::error];
use[std::crypto::hash];
use[std::crypto::x509];

internal func span[b: slice[u8], at: i64, len: i64] return[slice[u8]] {
    return b[(at as u64) until ((at + len) as u64)];
}

internal func content[b: slice[u8], t: der::Tlv] return[slice[u8]] {
    return b[(t.start as u64) until (t.next as u64)];
}

internal func whole[b: slice[u8], at: i64, t: der::Tlv] return[slice[u8]] {
    return b[(at as u64) until (t.next as u64)];
}

internal func bytes_eq[a: slice[u8], b: slice[u8]] return[bool] {
    if[a.len != b.len] { return false; };
    over[i = 0 until a.len] {
        if[a[i] != b[i]] { return false; };
    };
    return true;
}

internal func oid_is[b: slice[u8], t: der::Tlv, oid: slice[u8]] return[bool] {
    return t.tag == OID && t.len == (oid.len as i64) && bytes_eq[content[b, t], oid];
}

// an OBJECT IDENTIFIER body: non-empty, minimal base-128 arcs, last octet ends an arc
internal func valid_oid[b: slice[u8], t: der::Tlv] return[bool] {
    if[t.tag != OID || t.len < 1] { return false; };
    mut start_of_arc = true;
    over[i = 0 until (t.len as u64)] {
        expr c = b[(t.start as u64) + i];
        if[start_of_arc && c == 0x80] { return false; };
        set start_of_arc = (c & 0x80) == 0;
    };
    return start_of_arc;
}

internal func bool_value[b: slice[u8], t: der::Tlv] return[i64] {
    // DER BOOLEAN: 0x00 false, 0xff true; anything else is -1
    if[t.tag != BOOLEAN || t.len != 1] { return 0 - 1; };
    if[b[t.start] == 0xff] { return 1; };
    if[b[t.start] == 0] { return 0; };
    return 0 - 1;
}

private func valid_positive_integer[b: slice[u8], t: der::Tlv, max_len: i64] return[bool] {
    if[t.tag != INTEGER || t.len < 1 || t.len > max_len || (b[t.start] & 0x80) != 0] {
        return false;
    };
    if[t.len > 1 && b[t.start] == 0 && (b[t.start + 1] & 0x80) == 0] {
        return false;
    };
    mut nonzero = false;
    over[i = 0 until (t.len as u64)] {
        if[b[(t.start as u64) + i] != 0] { set nonzero = true; };
    };
    return nonzero;
}

// a canonical non-negative INTEGER (or ENUMERATED with `tag`) below 2^31
internal func small_value[b: slice[u8], t: der::Tlv, tag: u8] return[i64!error::CryptoError] {
    if[t.tag != tag || t.len < 1 || t.len > 5 || (b[t.start] & 0x80) != 0 ||
        (t.len > 1 && b[t.start] == 0 && (b[t.start + 1] & 0x80) == 0)] {
        return Err[error::CryptoError.Malformed];
    };
    mut v: i64 = 0;
    over[i = 0 until (t.len as u64)] {
        set v = (v << 8) | (b[(t.start as u64) + i] as i64);
    };
    if[v > 2147483647] { return Err[error::CryptoError.Malformed]; };
    return Ok[v];
}

internal func small_integer[b: slice[u8], t: der::Tlv] return[i64!error::CryptoError] {
    return small_value[b, t, INTEGER];
}

// a BIT STRING whose unused bits are zero and, for named bit lists, whose
// last octet is not all padding
internal func valid_bits[b: slice[u8], t: der::Tlv] return[bool] {
    if[t.len < 1 || b[t.start] > 7] { return false; };
    expr unused = b[t.start] as i64;
    if[t.len == 1] { return unused == 0; };
    expr last = b[t.next - 1];
    return unused == 0 || (last & ((1 << unused) - 1)) == 0;
}

// bit n (0 = most significant of the first octet) of a BIT STRING
internal func bit_set[b: slice[u8], t: der::Tlv, n: i64] return[bool] {
    expr octet = 1 + n / 8;
    if[octet >= t.len] { return false; };
    return (b[t.start + octet] & ((0x80 >> (n % 8)) as u8)) != 0;
}

// ───────────────────── algorithm identifiers ─────────────────────

// AlgorithmIdentifier for a SHA-2 hash, parameters absent or NULL
internal func parse_hash_alg[
    b: slice[u8],
    alg: der::Tlv,
    out: mut slice[hash::Algorithm],
] return[bool!error::CryptoError] {
    mut oid = der::tlv[];
    der::expect[b, alg.start, OID, oid]?;
    if[oid.next != alg.next] {
        mut null_tlv = der::tlv[];
        der::expect[b, oid.next, NULL_TAG, null_tlv]?;
        if[null_tlv.len != 0 || null_tlv.next != alg.next] {
            return Err[error::CryptoError.Malformed];
        };
    };
    if[oid_is[b, oid, OID_SHA256[..]]] { set out[0] = hash::Algorithm.Sha256; return Ok[true]; };
    if[oid_is[b, oid, OID_SHA384[..]]] { set out[0] = hash::Algorithm.Sha384; return Ok[true]; };
    if[oid_is[b, oid, OID_SHA512[..]]] { set out[0] = hash::Algorithm.Sha512; return Ok[true]; };
    if[oid_is[b, oid, OID_SHA1[..]]] { set out[0] = hash::Algorithm.Sha1; return Ok[true]; };
    return Ok[false];
}

// RSASSA-PSS-params (RFC 4055 §3.1). SHA-1 defaults parse but stay
// unsupported; the trailer field must be 1.
internal func parse_pss_params[b: slice[u8], seq: der::Tlv, out: SigParams] return[i64!error::CryptoError] {
    mut h: array[hash::Algorithm, 1] = [hash::Algorithm.Sha1];
    mut m: array[hash::Algorithm, 1] = [hash::Algorithm.Sha1];
    mut known_h                      = true;
    mut known_m                      = true;
    mut salt: i64                    = 20;
    mut at                           = seq.start;
    mut last_tag: i64                = 0 - 1;
    limit[at < seq.next] {
        mut f = der::tlv[];
        der::read[b, at, f]?;
        expr tag = (f.tag as i64) - 0xa0;
        if[tag < 0 || tag > 3 || tag <= last_tag] { return Err[error::CryptoError.Malformed]; };
        set last_tag = tag;
        if[tag == 0] {
            mut a = der::tlv[];
            der::expect[b, f.start, SEQUENCE, a]?;
            if[a.next != f.next] { return Err[error::CryptoError.Malformed]; };
            set known_h = parse_hash_alg[b, a, h[..]]?;
        } elif[tag == 1] {
            mut a = der::tlv[];
            der::expect[b, f.start, SEQUENCE, a]?;
            if[a.next != f.next] { return Err[error::CryptoError.Malformed]; };
            mut oid = der::tlv[];
            der::expect[b, a.start, OID, oid]?;
            if[!oid_is[b, oid, OID_MGF1[..]]] {
                set known_m = false;
            } else {
                mut ha = der::tlv[];
                der::expect[b, oid.next, SEQUENCE, ha]?;
                if[ha.next != a.next] { return Err[error::CryptoError.Malformed]; };
                set known_m = parse_hash_alg[b, ha, m[..]]?;
            };
        } elif[tag == 2] {
            mut s = der::tlv[];
            der::expect[b, f.start, INTEGER, s]?;
            if[s.next != f.next] { return Err[error::CryptoError.Malformed]; };
            set salt = small_integer[b, s]?;
        } else {
            mut t = der::tlv[];
            der::expect[b, f.start, INTEGER, t]?;
            if[t.next != f.next || small_integer[b, t]? != 1] {
                return Err[error::CryptoError.Malformed];
            };
        };
        set at = f.next;
    };
    set out.hash = h[0];
    set out.mgf  = m[0];
    set out.salt = salt;
    if[known_h && known_m && h[0] != hash::Algorithm.Sha1 && m[0] != hash::Algorithm.Sha1] {
        set out.alg = SignatureAlgorithm.RsaPss;
    } else {
        set out.alg = SignatureAlgorithm.Unsupported;
    };
    return Ok[0];
}

// A signature AlgorithmIdentifier SEQUENCE. Unknown algorithms parse as
// Unsupported (never verified) when their parameter is one DER value.
func parse_signature_params[b: slice[u8], alg: der::Tlv, out: SigParams] return[i64!error::CryptoError] {
    set out.alg  = SignatureAlgorithm.Unsupported;
    set out.hash = hash::Algorithm.Sha256;
    set out.mgf  = hash::Algorithm.Sha256;
    set out.salt = 0;
    mut oid      = der::tlv[];
    der::expect[b, alg.start, OID, oid]?;
    expr rsa_v15 = oid_is[b, oid, OID_RSA_SHA256[..]] || oid_is[b, oid, OID_RSA_SHA384[..]] ||
        oid_is[b, oid, OID_RSA_SHA512[..]];
    if[rsa_v15] {
        if[oid.next != alg.next] {
            mut null_tlv = der::tlv[];
            der::expect[b, oid.next, NULL_TAG, null_tlv]?;
            if[null_tlv.len != 0 || null_tlv.next != alg.next] {
                return Err[error::CryptoError.Malformed];
            };
        };
        if[oid_is[b, oid, OID_RSA_SHA256[..]]] {
            set out.alg = SignatureAlgorithm.RsaSha256;
        } elif[oid_is[b, oid, OID_RSA_SHA384[..]]] {
            set out.alg  = SignatureAlgorithm.RsaSha384;
            set out.hash = hash::Algorithm.Sha384;
        } else {
            set out.alg  = SignatureAlgorithm.RsaSha512;
            set out.hash = hash::Algorithm.Sha512;
        };
        return Ok[0];
    };
    if[oid_is[b, oid, OID_RSA_PSS[..]]] {
        // RFC 4055: parameters are required in a signature AlgorithmIdentifier
        mut p = der::tlv[];
        der::expect[b, oid.next, SEQUENCE, p]?;
        if[p.next != alg.next] { return Err[error::CryptoError.Malformed]; };
        return parse_pss_params[b, p, out];
    };
    expr ec = oid_is[b, oid, OID_ECDSA_SHA256[..]] || oid_is[b, oid, OID_ECDSA_SHA384[..]] ||
        oid_is[b, oid, OID_ECDSA_SHA512[..]] || oid_is[b, oid, OID_ED25519[..]];
    if[ec] {
        if[oid.next != alg.next] { return Err[error::CryptoError.Malformed]; };
        if[oid_is[b, oid, OID_ECDSA_SHA256[..]]] {
            set out.alg = SignatureAlgorithm.EcdsaSha256;
        } elif[oid_is[b, oid, OID_ECDSA_SHA384[..]]] {
            set out.alg  = SignatureAlgorithm.EcdsaSha384;
            set out.hash = hash::Algorithm.Sha384;
        } elif[oid_is[b, oid, OID_ECDSA_SHA512[..]]] {
            set out.alg  = SignatureAlgorithm.EcdsaSha512;
            set out.hash = hash::Algorithm.Sha512;
        } else {
            set out.alg = SignatureAlgorithm.Ed25519;
        };
        return Ok[0];
    };
    if[oid.next != alg.next] {
        mut params = der::tlv[];
        der::read[b, oid.next, params]?;
        if[params.next != alg.next] { return Err[error::CryptoError.Malformed]; };
    };
    return Ok[0];
}
