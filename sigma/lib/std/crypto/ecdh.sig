/*
 * std/crypto/ecdh — Diffie-Hellman key agreement over X25519 (RFC 7748)
 * and NIST P-256 / P-384 (SEC1), behind one Curve choice. Shared secrets are
 * raw key material: run them through HKDF before using them as keys.
 *
 *   mut sk: array[u8, 32];  mut pk: array[u8, 65];
 *   expr pn = ecdh::keypair[ecdh::Curve.X25519, sk[..], pk[..]]?;   // 32 or 65
 *   mut z: array[u8, 32];
 *   ecdh::shared[ecdh::Curve.X25519, sk[..], their_pk, z[..]]?;
 */

mode[functional];

use[std::crypto::x25519];
use[std::crypto::ecdsa];
use[std::crypto::p384];
use[std::crypto::error];

store[enum] Curve {
    X25519;
    P256;
    P384;
}

func public_len[c: Curve] return[i64] {
    return match c {
        X25519 => 32,
        P256 => 65,
        P384 => 97,
    };
}

func keypair[c: Curve, sk: mut slice[u8], pk: mut slice[u8]] return[i64!error::CryptoError] {
    return match c {
        X25519 => x25519::keypair[sk, pk],
        P256 => ecdsa::keypair[sk, pk],
        P384 => p384::keypair[sk, pk],
    };
}

func public_key[c: Curve, sk: slice[u8], pk: mut slice[u8]] return[i64!error::CryptoError] {
    return match c {
        X25519 => x25519::public_key[sk, pk],
        P256 => ecdsa::public_key[sk, pk],
        P384 => p384::public_key[sk, pk],
    };
}

// the shared secret is the affine x coordinate (32 bytes on P-256, 48 on P-384)
func shared[c: Curve, sk: slice[u8], their: slice[u8], out: mut slice[u8]] return[i64!error::CryptoError] {
    if[c == Curve.X25519] {
        return x25519::shared[sk, their, out];
    };
    if[c == Curve.P384] {
        if[sk.len != 48 || out.len < 48] {
            return Err[error::CryptoError.InvalidArgument];
        };
        expr d384 = p384::be_of[sk];
        if[!p384::valid_scalar[d384]] {
            return Err[error::CryptoError.InvalidArgument];
        };
        mut q384: array[p384::Point, 1];
        if[!p384::decode_point[their, q384[..]]] {
            return Err[error::CryptoError.WeakKey];
        };
        mut xy384: array[p384::Fe, 2];
        if[!p384::affine[p384::mul[d384, q384[0]], xy384[..]]] {
            return Err[error::CryptoError.WeakKey];
        };
        p384::put_be[xy384[0], out[0 until 48]];
        return Ok[48];
    };
    if[sk.len != 32 || out.len < 32] {
        return Err[error::CryptoError.InvalidArgument];
    };
    expr d = ecdsa::be_of[sk];
    if[!ecdsa::valid_scalar[d]] {
        return Err[error::CryptoError.InvalidArgument];
    };
    mut q: array[ecdsa::Point, 1];
    if[!ecdsa::decode_point[their, q[..]]] {
        return Err[error::CryptoError.WeakKey];
    };
    mut xy: array[ecdsa::Fe, 2];
    if[!ecdsa::affine[ecdsa::mul[d, q[0]], xy[..]]] {
        return Err[error::CryptoError.WeakKey];
    };
    ecdsa::put_be[xy[0], out[0 until 32]];
    return Ok[32];
}
