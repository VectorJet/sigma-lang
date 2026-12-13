/*
 * std/crypto/der — the slice of ASN.1 DER that keys and signatures use:
 * a TLV reader, ECDSA signatures (SEQUENCE { r INTEGER, s INTEGER }), and
 * SubjectPublicKeyInfo / PKCS #8 for Ed25519, X25519, P-256 and P-384.
 *
 *   mut t: der::Tlv;  der::read[buf, 0, t]?;  // tag, content start, length
 *   expr n = der::ecdsa_sig_encode[rs64, out[..]]?;
 *   der::ecdsa_sig_decode[der_sig, rs[..]]?;
 *   expr n = der::spki_encode[der::KeyKind.Ed25519, pk, out[..]]?;
 *   expr k = der::spki_decode[spki, pk[..]]?;         // KeyKind
 *   der::pkcs8_decode[pkcs8, sk[..]]?;                // the raw secret
 *
 * Only definite lengths up to 2^24 are accepted, as DER requires.
 */

mode[functional];

use[std::crypto::ct];
use[std::crypto::error];

const SEQUENCE: u8     = 0x30;
const INTEGER: u8      = 0x02;
const BIT_STRING: u8   = 0x03;
const OCTET_STRING: u8 = 0x04;
const OID: u8          = 0x06;

store[enum] KeyKind {
    Ed25519;
    X25519;
    P256;
    P384;
}

store Tlv {
    mut tag:   u8;
    mut start: i64; // first content byte
    mut len:   i64;
    mut next:  i64; // first byte after the element
}

// one element at b[at]; Malformed on truncation or a non-minimal length
func read[b: slice[u8], at: i64, t: Tlv] return[i64!error::CryptoError] {
    expr n = b.len as i64;
    if[at + 2 > n] {
        return Err[error::CryptoError.Malformed];
    };
    set t.tag    = b[at];
    expr l0      = b[at + 1] as i64;
    mut hdr: i64 = 2;
    mut len: i64 = l0;
    if[l0 >= 128] {
        expr k = l0 - 128;
        if[k < 1 || k > 3 || at + 2 + k > n] {
            return Err[error::CryptoError.Malformed];
        };
        set len = 0;
        over[i = 0 until (k as u64)] {
            set len = (len << 8) | (b[at + 2 + (i as i64)] as i64);
        };
        if[len < 128 || (k > 1 && b[at + 2] == 0)] {
            return Err[error::CryptoError.Malformed];
        };
        set hdr = 2 + k;
    };
    if[at + hdr + len > n] {
        return Err[error::CryptoError.Malformed];
    };
    set t.start = at + hdr;
    set t.len   = len;
    set t.next  = at + hdr + len;
    return Ok[t.next];
}

func expect[b: slice[u8], at: i64, tag: u8, t: Tlv] return[i64!error::CryptoError] {
    read[b, at, t]?;
    if[t.tag != tag] {
        return Err[error::CryptoError.Malformed];
    };
    return Ok[t.next];
}

func tlv[] return[Tlv] {
    return Tlv[tag = 0, start = 0, len = 0, next = 0];
}

// write a header for tag/len at out[at]; returns the new position
func put_header[out: mut slice[u8], at: i64, tag: u8, len: i64] return[i64!error::CryptoError] {
    mut need: i64 = 2;
    if[len >= 256] {
        set need = 4;
    } elif[len >= 128] {
        set need = 3;
    };
    if[at + need + len > (out.len as i64)] {
        return Err[error::CryptoError.BufferTooSmall];
    };
    set out[at] = tag;
    if[len < 128] {
        set out[at + 1] = len as u8;
    } elif[len < 256] {
        set out[at + 1] = 0x81;
        set out[at + 2] = len as u8;
    } else {
        set out[at + 1] = 0x82;
        set out[at + 2] = (len >> 8) as u8;
        set out[at + 3] = (len & 255) as u8;
    };
    return Ok[at + need];
}

func put_bytes[out: mut slice[u8], at: i64, b: slice[u8]] return[i64!error::CryptoError] {
    if[at + (b.len as i64) > (out.len as i64)] {
        return Err[error::CryptoError.BufferTooSmall];
    };
    over[i = 0 until b.len] {
        set out[(at as u64) + i] = b[i];
    };
    return Ok[at + (b.len as i64)];
}

// ---- ECDSA signatures ----------------------------------------------------------------------------------------------

// a 32-byte big-endian unsigned value as INTEGER content: leading zeros
// dropped, a 0x00 added when the top bit is set
func int_len[v: slice[u8]] return[i64] {
    mut i: i64 = 0;
    limit[i < 31 && v[i] == 0] {
        set i += 1;
    };
    mut n = 32 - i;
    if[v[i] >= 128] {
        set n += 1;
    };
    return n;
}

func put_int[out: mut slice[u8], at0: i64, v: slice[u8]] return[i64!error::CryptoError] {
    mut i: i64 = 0;
    limit[i < 31 && v[i] == 0] {
        set i += 1;
    };
    mut at = put_header[out, at0, INTEGER, int_len[v]]?;
    if[v[i] >= 128] {
        set out[at] = 0;
        set at += 1;
    };
    return put_bytes[out, at, v[(i as u64) until 32]];
}

// r || s (64 bytes) to DER; at most 72 bytes
func ecdsa_sig_encode[rs: slice[u8], out: mut slice[u8]] return[i64!error::CryptoError] {
    if[rs.len != 64] {
        return Err[error::CryptoError.InvalidArgument];
    };
    expr lr = int_len[rs[0 until 32]];
    expr ls = int_len[rs[32 until 64]];
    mut at  = put_header[out, 0, SEQUENCE, lr + ls + 4]?;
    set at  = put_int[out, at, rs[0 until 32]]?;
    return put_int[out, at, rs[32 until 64]];
}

// one INTEGER into 32 right-aligned bytes
func get_int[b: slice[u8], t: Tlv, out: mut slice[u8]] return[i64!error::CryptoError] {
    mut s = t.start;
    mut n = t.len;
    if[n == 0 || (b[s] >= 128)] {
        return Err[error::CryptoError.Malformed];
    };
    if[n > 1 && b[s] == 0] {
        if[b[s + 1] < 128] {
            return Err[error::CryptoError.Malformed];
        };
        set s += 1;
        set n -= 1;
    };
    if[n > 32] {
        return Err[error::CryptoError.Malformed];
    };
    over[i = 0 until 32] {
        set out[i] = 0;
    };
    over[i = 0 until (n as u64)] {
        set out[((32 - n) as u64) + i] = b[(s as u64) + i];
    };
    return Ok[32];
}

func ecdsa_sig_decode[sig: slice[u8], rs: mut slice[u8]] return[i64!error::CryptoError] {
    if[rs.len < 64] {
        return Err[error::CryptoError.BufferTooSmall];
    };
    mut seq = tlv[];
    expect[sig, 0, SEQUENCE, seq]?;
    if[seq.next != (sig.len as i64)] {
        return Err[error::CryptoError.Malformed];
    };
    mut r = tlv[];
    expect[sig, seq.start, INTEGER, r]?;
    mut s = tlv[];
    expect[sig, r.next, INTEGER, s]?;
    if[s.next != seq.next] {
        return Err[error::CryptoError.Malformed];
    };
    get_int[sig, r, rs[0 until 32]]?;
    get_int[sig, s, rs[32 until 64]]?;
    return Ok[64];
}

// P-384's 48-byte INTEGERs. ECDSA's ASN.1 signature remains the same
// SEQUENCE { r INTEGER, s INTEGER } shape, with each component up to 49 bytes.
private func int_len_48[v: slice[u8]] return[i64] {
    mut i: i64 = 0;
    limit[i < 47 && v[i] == 0] {
        set i += 1;
    };
    mut n = 48 - i;
    if[v[i] >= 128] {
        set n += 1;
    };
    return n;
}

private func put_int_48[out: mut slice[u8], at0: i64, v: slice[u8]] return[i64!error::CryptoError] {
    mut i: i64 = 0;
    limit[i < 47 && v[i] == 0] {
        set i += 1;
    };
    mut at = put_header[out, at0, INTEGER, int_len_48[v]]?;
    if[v[i] >= 128] {
        set out[at] = 0;
        set at += 1;
    };
    return put_bytes[out, at, v[(i as u64) until 48]];
}

func ecdsa_p384_sig_encode[rs: slice[u8], out: mut slice[u8]] return[i64!error::CryptoError] {
    if[rs.len != 96] {
        return Err[error::CryptoError.InvalidArgument];
    };
    expr lr = int_len_48[rs[0 until 48]];
    expr ls = int_len_48[rs[48 until 96]];
    mut at  = put_header[out, 0, SEQUENCE, lr + ls + 4]?;
    set at  = put_int_48[out, at, rs[0 until 48]]?;
    return put_int_48[out, at, rs[48 until 96]];
}

private func get_int_48[b: slice[u8], t: Tlv, out: mut slice[u8]] return[i64!error::CryptoError] {
    mut s = t.start;
    mut n = t.len;
    if[n == 0 || (b[s] & 0x80) != 0] {
        return Err[error::CryptoError.Malformed];
    };
    if[n > 1 && b[s] == 0] {
        if[(b[s + 1] & 0x80) == 0] {
            return Err[error::CryptoError.Malformed];
        };
        set s += 1;
        set n -= 1;
    };
    if[n > 48] {
        return Err[error::CryptoError.Malformed];
    };
    over[i = 0 until 48] {
        set out[i] = 0;
    };
    over[i = 0 until (n as u64)] {
        set out[((48 - n) as u64) + i] = b[(s as u64) + i];
    };
    return Ok[48];
}

func ecdsa_p384_sig_decode[sig: slice[u8], rs: mut slice[u8]] return[i64!error::CryptoError] {
    if[rs.len < 96] {
        return Err[error::CryptoError.BufferTooSmall];
    };
    mut seq = tlv[];
    expect[sig, 0, SEQUENCE, seq]?;
    if[seq.next != (sig.len as i64)] {
        return Err[error::CryptoError.Malformed];
    };
    mut r = tlv[];
    expect[sig, seq.start, INTEGER, r]?;
    mut s = tlv[];
    expect[sig, r.next, INTEGER, s]?;
    if[s.next != seq.next] {
        return Err[error::CryptoError.Malformed];
    };
    get_int_48[sig, r, rs[0 until 48]]?;
    get_int_48[sig, s, rs[48 until 96]]?;
    return Ok[96];
}

// ---- SubjectPublicKeyInfo / PKCS #8 --------------------------------------------------------------------------------

// AlgorithmIdentifier contents (the bytes inside its SEQUENCE)
expr ALG_ED25519: array[u8, 5] = [0x06, 0x03, 0x2b, 0x65, 0x70];
expr ALG_X25519: array[u8, 5]  = [0x06, 0x03, 0x2b, 0x65, 0x6e];
expr ALG_P256: array[u8, 19] = [
    0x06,
    0x07,
    0x2a,
    0x86,
    0x48,
    0xce,
    0x3d,
    0x02,
    0x01,
    0x06,
    0x08,
    0x2a,
    0x86,
    0x48,
    0xce,
    0x3d,
    0x03,
    0x01,
    0x07,
];
expr ALG_P384: array[u8, 16] = [
    0x06,
    0x07,
    0x2a,
    0x86,
    0x48,
    0xce,
    0x3d,
    0x02,
    0x01,
    0x06,
    0x05,
    0x2b,
    0x81,
    0x04,
    0x00,
    0x22,
];

func key_len[k: KeyKind] return[i64] {
    return match k {
        P256 => 65,
        P384 => 97,
        _ => 32,
    };
}

func put_alg[k: KeyKind, out: mut slice[u8], at0: i64] return[i64!error::CryptoError] {
    return match k {
        Ed25519 => put_bytes[out, put_header[out, at0, SEQUENCE, 5]?, ALG_ED25519[..]],
        X25519 => put_bytes[out, put_header[out, at0, SEQUENCE, 5]?, ALG_X25519[..]],
        P256 => put_bytes[out, put_header[out, at0, SEQUENCE, 19]?, ALG_P256[..]],
        P384 => put_bytes[out, put_header[out, at0, SEQUENCE, 16]?, ALG_P384[..]],
    };
}

func alg_len[k: KeyKind] return[i64] {
    return match k {
        P256 => 21,
        P384 => 18,
        _ => 7,
    };
}

// which key kind an AlgorithmIdentifier SEQUENCE names
func alg_kind[b: slice[u8], t: Tlv, out: mut slice[KeyKind]] return[bool] {
    expr c = b[(t.start as u64) until (t.next as u64)];
    if[ct::eq[c, ALG_ED25519[..]]] {
        set out[0] = KeyKind.Ed25519;
        return true;
    };
    if[ct::eq[c, ALG_X25519[..]]] {
        set out[0] = KeyKind.X25519;
        return true;
    };
    if[ct::eq[c, ALG_P256[..]]] {
        set out[0] = KeyKind.P256;
        return true;
    };
    if[ct::eq[c, ALG_P384[..]]] {
        set out[0] = KeyKind.P384;
        return true;
    };
    return false;
}

func spki_encode[k: KeyKind, pk: slice[u8], out: mut slice[u8]] return[i64!error::CryptoError] {
    expr kl = key_len[k];
    if[(pk.len as i64) != kl] {
        return Err[error::CryptoError.InvalidArgument];
    };
    mut at = put_header[out, 0, SEQUENCE, alg_len[k] + kl + 3]?;
    set at = put_alg[k, out, at]?;
    set at = put_header[out, at, BIT_STRING, kl + 1]?;
    set at = put_bytes[out, at, "\x00" as slice[u8]]?;
    return put_bytes[out, at, pk];
}

// the raw public key into pk; returns its kind
func spki_decode[der: slice[u8], pk: mut slice[u8]] return[KeyKind!error::CryptoError] {
    mut seq = tlv[];
    expect[der, 0, SEQUENCE, seq]?;
    mut alg = tlv[];
    expect[der, seq.start, SEQUENCE, alg]?;
    mut kind: array[KeyKind, 1];
    if[!alg_kind[der, alg, kind[..]]] {
        return Err[error::CryptoError.Malformed];
    };
    mut bs = tlv[];
    expect[der, alg.next, BIT_STRING, bs]?;
    expr kl = key_len[kind[0]];
    if[bs.len != kl + 1 || der[bs.start] != 0 || (pk.len as i64) < kl] {
        return Err[error::CryptoError.Malformed];
    };
    over[i = 0 until (kl as u64)] {
        set pk[i] = der[((bs.start + 1) as u64) + i];
    };
    return Ok[kind[0]];
}

// PKCS #8 for an Ed25519 / X25519 32-byte secret (RFC 8410)
func pkcs8_encode[k: KeyKind, sk: slice[u8], out: mut slice[u8]] return[i64!error::CryptoError] {
    if[k == KeyKind.P384] {
        if[sk.len != 48] {
            return Err[error::CryptoError.InvalidArgument];
        };
        mut at = put_header[out, 0, SEQUENCE, 78]?;
        set at = put_bytes[out, at, "\x02\x01\x00" as slice[u8]]?;
        set at = put_alg[k, out, at]?;
        set at = put_header[out, at, OCTET_STRING, 55]?;
        set at = put_header[out, at, SEQUENCE, 53]?;
        set at = put_bytes[out, at, "\x02\x01\x01" as slice[u8]]?;
        set at = put_header[out, at, OCTET_STRING, 48]?;
        return put_bytes[out, at, sk];
    };
    if[k == KeyKind.P256 || sk.len != 32] {
        return Err[error::CryptoError.InvalidArgument];
    };
    mut at = put_header[out, 0, SEQUENCE, 3 + alg_len[k] + 36]?;
    set at = put_bytes[out, at, "\x02\x01\x00" as slice[u8]]?;
    set at = put_alg[k, out, at]?;
    set at = put_header[out, at, OCTET_STRING, 34]?;
    set at = put_header[out, at, OCTET_STRING, 32]?;
    return put_bytes[out, at, sk];
}

// the 32-byte secret from PKCS #8 (Ed25519, X25519, or P-256 whose inner
// ECPrivateKey holds it); returns the kind
func pkcs8_decode[der: slice[u8], sk: mut slice[u8]] return[KeyKind!error::CryptoError] {
    mut seq = tlv[];
    expect[der, 0, SEQUENCE, seq]?;
    mut ver = tlv[];
    expect[der, seq.start, INTEGER, ver]?;
    mut alg = tlv[];
    expect[der, ver.next, SEQUENCE, alg]?;
    mut kind: array[KeyKind, 1];
    if[!alg_kind[der, alg, kind[..]]] {
        return Err[error::CryptoError.Malformed];
    };
    mut os = tlv[];
    expect[der, alg.next, OCTET_STRING, os]?;
    mut inner = tlv[];
    if[kind[0] == KeyKind.P256 || kind[0] == KeyKind.P384] {
        // ECPrivateKey ::= SEQUENCE { version INTEGER, privateKey OCTET STRING, ... }
        mut ec = tlv[];
        expect[der, os.start, SEQUENCE, ec]?;
        mut v = tlv[];
        expect[der, ec.start, INTEGER, v]?;
        expect[der, v.next, OCTET_STRING, inner]?;
    } else {
        expect[der, os.start, OCTET_STRING, inner]?;
    };
    mut secret_len: i64 = 32;
    if[kind[0] == KeyKind.P384] {
        set secret_len = 48;
    };
    if[(sk.len as i64) < secret_len] {
        return Err[error::CryptoError.BufferTooSmall];
    };
    if[inner.len != secret_len] {
        return Err[error::CryptoError.Malformed];
    };
    over[i = 0 until (secret_len as u64)] {
        set sk[i] = der[(inner.start as u64) + i];
    };
    return Ok[kind[0]];
}
