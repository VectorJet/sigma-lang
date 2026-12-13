/*
 * std/crypto/aead — authenticated encryption: the ChaCha20-Poly1305 AEAD (RFC 8439) and
 * XChaCha20-Poly1305 (24-byte nonces, safe to pick at random).
 *
 *   // out.len >= plain.len + 16: ciphertext then the 16-byte tag
 *   aead::seal[key, nonce, aad, plain, out[..]]?;
 *   // plain.len >= sealed.len - 16; fails with AuthenticationFailed and
 *   // writes nothing when the tag does not match
 *   aead::open[key, nonce, aad, sealed, plain[..]]?;
 *
 * Never reuse a (key, nonce) pair with the 12-byte form; use the X form
 * with random::fill for random nonces.
 *
 * Any AEAD by Algorithm (AES-GCM comes from std::crypto::gcm):
 *
 *   aead::seal_with[aead::Algorithm.Aes256Gcm, key, nonce, aad, plain, out[..]]?;
 *   aead::key_len[a]  aead::nonce_len[a]  aead::TAG_LEN
 */

mode[functional];

use[std::crypto::chacha20];
use[std::crypto::gcm];
use[std::crypto::poly1305];
use[std::crypto::bits];
use[std::crypto::ct];
use[std::crypto::error];

const TAG_LEN: i64    = 16;
const KEY_LEN: i64    = 32;
const NONCE_LEN: i64  = 12;
const XNONCE_LEN: i64 = 24;

func pad16[m: poly1305::Poly1305, n: i64] {
    mut z: array[u8, 16];
    expr r = n % 16;
    if[r != 0] {
        m.update[z[0 until ((16 - r) as u64)]];
    };
}

func tag_of[key: slice[u8], nonce: slice[u8], aad: slice[u8], ct_: slice[u8], tag: mut slice[u8]] {
    mut otk: array[u8, 64];
    chacha20::block[key, 0, nonce, otk[..]];
    mut m = poly1305::new[otk[0 until 32]];
    m.update[aad];
    pad16[m, aad.len as i64];
    m.update[ct_];
    pad16[m, ct_.len as i64];
    mut lens: array[u8, 16];
    bits::put_le64[lens[..], 0, aad.len as u64];
    bits::put_le64[lens[..], 8, ct_.len as u64];
    m.update[lens[..]];
    m.final[tag];
    ct::zero[otk[..]];
}

func seal[
    key: slice[u8],
    nonce: slice[u8],
    aad: slice[u8],
    plain: slice[u8],
    out: mut slice[u8],
] return[i64!error::CryptoError] {
    expr n = plain.len;
    if[key.len != 32 || nonce.len != 12] {
        return Err[error::CryptoError.InvalidArgument];
    };
    if[out.len < n + 16] {
        return Err[error::CryptoError.BufferTooSmall];
    };
    chacha20::apply[key, nonce, 1, plain, out[0 until n]]?;
    tag_of[key, nonce, aad, out[0 until n], out[n until n + 16]];
    return Ok[(n + 16) as i64];
}

func open[
    key: slice[u8],
    nonce: slice[u8],
    aad: slice[u8],
    sealed: slice[u8],
    out: mut slice[u8],
] return[i64!error::CryptoError] {
    if[key.len != 32 || nonce.len != 12 || sealed.len < 16] {
        return Err[error::CryptoError.InvalidArgument];
    };
    expr n = sealed.len - 16;
    if[out.len < n] {
        return Err[error::CryptoError.BufferTooSmall];
    };
    mut tag: array[u8, 16];
    tag_of[key, nonce, aad, sealed[0 until n], tag[..]];
    if[!ct::eq[tag[..], sealed[n until sealed.len]]] {
        return Err[error::CryptoError.AuthenticationFailed];
    };
    chacha20::apply[key, nonce, 1, sealed[0 until n], out[0 until n]]?;
    return Ok[n as i64];
}

// XChaCha20-Poly1305: subkey = HChaCha20(key, nonce[0..16]), then the
// 12-byte form with nonce 0000 || nonce[16..24]
func xsplit[key: slice[u8], nonce: slice[u8], sub: mut slice[u8], n12: mut slice[u8]] return[i64!error::CryptoError] {
    if[key.len != 32 || nonce.len != 24] {
        return Err[error::CryptoError.InvalidArgument];
    };
    chacha20::hchacha20[key, nonce[0 until 16], sub];
    over[i = 0 until 8] {
        set n12[4 + i] = nonce[16 + i];
    };
    return Ok[0];
}

func xseal[
    key: slice[u8],
    nonce: slice[u8],
    aad: slice[u8],
    plain: slice[u8],
    out: mut slice[u8],
] return[i64!error::CryptoError] {
    mut sub: array[u8, 32];
    mut n12: array[u8, 12];
    xsplit[key, nonce, sub[..], n12[..]]?;
    expr r = seal[sub[..], n12[..], aad, plain, out];
    ct::zero[sub[..]];
    return r;
}

func xopen[
    key: slice[u8],
    nonce: slice[u8],
    aad: slice[u8],
    sealed: slice[u8],
    out: mut slice[u8],
] return[i64!error::CryptoError] {
    mut sub: array[u8, 32];
    mut n12: array[u8, 12];
    xsplit[key, nonce, sub[..], n12[..]]?;
    expr r = open[sub[..], n12[..], aad, sealed, out];
    ct::zero[sub[..]];
    return r;
}

// ---- by algorithm --------------------------------------------------------------------------------------------------

store[enum] Algorithm {
    ChaCha20Poly1305;
    XChaCha20Poly1305;
    Aes128Gcm;
    Aes256Gcm;
}

func key_len[a: Algorithm] return[i64] {
    return match a {
        Aes128Gcm => 16,
        _ => 32,
    };
}

func nonce_len[a: Algorithm] return[i64] {
    return match a {
        XChaCha20Poly1305 => 24,
        _ => 12,
    };
}

func seal_with[
    a: Algorithm,
    key: slice[u8],
    nonce: slice[u8],
    aad: slice[u8],
    plain: slice[u8],
    out: mut slice[u8],
] return[i64!error::CryptoError] {
    if[(key.len as i64) != key_len[a] || (nonce.len as i64) != nonce_len[a]] {
        return Err[error::CryptoError.InvalidArgument];
    };
    return match a {
        ChaCha20Poly1305 => seal[key, nonce, aad, plain, out],
        XChaCha20Poly1305 => xseal[key, nonce, aad, plain, out],
        _ => gcm_seal[key, nonce, aad, plain, out],
    };
}

func open_with[
    a: Algorithm,
    key: slice[u8],
    nonce: slice[u8],
    aad: slice[u8],
    sealed: slice[u8],
    out: mut slice[u8],
] return[i64!error::CryptoError] {
    if[(key.len as i64) != key_len[a] || (nonce.len as i64) != nonce_len[a]] {
        return Err[error::CryptoError.InvalidArgument];
    };
    return match a {
        ChaCha20Poly1305 => open[key, nonce, aad, sealed, out],
        XChaCha20Poly1305 => xopen[key, nonce, aad, sealed, out],
        _ => gcm_open[key, nonce, aad, sealed, out],
    };
}

func gcm_seal[
    key: slice[u8],
    nonce: slice[u8],
    aad: slice[u8],
    plain: slice[u8],
    out: mut slice[u8],
] return[i64!error::CryptoError] {
    mut g  = gcm::new[key]?;
    expr r = g.seal[nonce, aad, plain, out];
    g.k.wipe[];
    return r;
}

func gcm_open[
    key: slice[u8],
    nonce: slice[u8],
    aad: slice[u8],
    sealed: slice[u8],
    out: mut slice[u8],
] return[i64!error::CryptoError] {
    mut g  = gcm::new[key]?;
    expr r = g.open[nonce, aad, sealed, out];
    g.k.wipe[];
    return r;
}
