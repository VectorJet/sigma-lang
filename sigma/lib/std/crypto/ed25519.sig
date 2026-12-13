/*
 * std/crypto/ed25519 — Ed25519 signatures (RFC 8032, pure EdDSA) on the
 * twisted Edwards form of Curve25519, using the GF(2^255 - 19) arithmetic
 * of std::crypto::x25519 and Sigma's wide integers for scalars mod L.
 *
 *   mut seed: array[u8, 32];  mut pk: array[u8, 32];
 *   ed25519::keypair[seed[..], pk[..]]?;
 *   mut sig: array[u8, 64];
 *   ed25519::sign[seed, msg, sig[..]]?;
 *   if[ed25519::verify[pk, msg, sig]] { ... }
 *
 * Points use extended coordinates (X:Y:Z:T) and the complete addition
 * law; scalar multiplication always adds and selects with a mask.
 * Verification is cofactorless and rejects non-canonical S.
 */

mode[functional];

use[std::crypto::x25519];
use[std::crypto::sha2];
use[std::crypto::random];
use[std::crypto::ct];
use[std::crypto::error];

type Fe = u[256];
type Sc = u[512];

const SEED_LEN: i64   = 32;
const PUBLIC_LEN: i64 = 32;
const SIG_LEN: i64    = 64;

store Point {
    mut x: Fe;
    mut y: Fe;
    mut z: Fe;
    mut t: Fe;
}

func d[] return[Fe] {
    return x25519::fe_limbs[0x75eb4dca135978a3, 0x00700a4d4141d8ab, 0x8cc740797779e898, 0x52036cee2b6ffe73];
}

func sqrt_m1[] return[Fe] {
    return x25519::fe_limbs[0xc4ee1b274a0ea0b0, 0x2f431806ad2fe478, 0x2b4d00993dfbd7a7, 0x2b8324804fc1df0b];
}

// L = 2^252 + 27742317777372353535851937790883648493
func order[] return[Sc] {
    return (x25519::fe_limbs[0x5812631a5cf5d3ed, 0x14def9dea2f79cd6, 0, 0x1000000000000000]) as Sc;
}

func identity[] return[Point] {
    return Point[x = 0, y = 1, z = 1, t = 0];
}

func base[] return[Point] {
    expr bx = x25519::fe_limbs[0xc9562d608f25d51a, 0x692cc7609525a7b2, 0xc0a4e231fdd6dc5c, 0x216936d3cd6e53fe];
    expr by = x25519::fe_limbs[0x6666666666666658, 0x6666666666666666, 0x6666666666666666, 0x6666666666666666];
    return Point[x = bx, y = by, z = 1, t = x25519::fe_mul[bx, by]];
}

func add[p: Point, q: Point] return[Point] {
    expr a  = x25519::fe_mul[x25519::fe_sub[p.y, p.x], x25519::fe_sub[q.y, q.x]];
    expr b  = x25519::fe_mul[x25519::fe_add[p.y, p.x], x25519::fe_add[q.y, q.x]];
    expr c  = x25519::fe_mul[x25519::fe_mul[p.t, x25519::fe_add[d[], d[]]], q.t];
    expr dd = x25519::fe_mul[x25519::fe_add[p.z, p.z], q.z];
    expr e  = x25519::fe_sub[b, a];
    expr f  = x25519::fe_sub[dd, c];
    expr g  = x25519::fe_add[dd, c];
    expr h  = x25519::fe_add[b, a];
    return Point[
        x = x25519::fe_mul[e, f],
        y = x25519::fe_mul[g, h],
        z = x25519::fe_mul[f, g],
        t = x25519::fe_mul[e, h],
    ];
}

func select_point[c: u64, a: Point, b: Point] return[Point] {
    return Point[
        x = x25519::fe_select[c, a.x, b.x],
        y = x25519::fe_select[c, a.y, b.y],
        z = x25519::fe_select[c, a.z, b.z],
        t = x25519::fe_select[c, a.t, b.t],
    ];
}

// k * p for a scalar below 2^256, always doubling and adding
func mul[k: Sc, p: Point] return[Point] {
    mut r      = identity[];
    mut i: i64 = 255;
    limit[i >= 0][i -= 1] {
        set r    = add[r, r];
        expr s   = add[r, p];
        expr bit = ((k >> (i as u64)) & 1) as u64;
        set r    = select_point[bit, s, r];
    };
    return r;
}

func encode[p: Point, out: mut slice[u8]] {
    expr zi = x25519::fe_inv[p.z];
    expr x  = x25519::fe_mul[p.x, zi];
    expr y  = x25519::fe_mul[p.y, zi];
    x25519::fe_to_bytes[y, out];
    set out[31] = out[31] | ((x25519::fe_is_negative[x] as u8) << 7);
}

// RFC 8032 5.1.3; false for an invalid encoding
func decode[b: slice[u8], out: mut slice[Point]] return[bool] {
    mut yv: Fe = 0;
    mut i: i64 = 31;
    limit[i >= 0][i -= 1] {
        set yv = (yv << 8) | (b[i] as Fe);
    };
    expr sign = ((yv >> 255) & 1) as u64;
    set yv    = yv & (((1 as Fe) << 255) - 1);
    if[yv >= x25519::fe_p[]] {
        return false;
    };
    expr y2 = x25519::fe_sq[yv];
    expr u  = x25519::fe_sub[y2, 1];
    expr v  = x25519::fe_add[x25519::fe_mul[d[], y2], 1];
    // x = u v^3 (u v^7)^((p - 5) / 8)
    expr v3  = x25519::fe_mul[x25519::fe_sq[v], v];
    expr v7  = x25519::fe_mul[x25519::fe_sq[v3], v];
    expr e   = (x25519::fe_p[] - 5) >> 3;
    mut x    = x25519::fe_mul[x25519::fe_mul[u, v3], x25519::fe_pow[x25519::fe_mul[u, v7], e]];
    expr vx2 = x25519::fe_mul[v, x25519::fe_sq[x]];
    if[vx2 != u] {
        if[vx2 != x25519::fe_neg[u]] {
            return false;
        };
        set x = x25519::fe_mul[x, sqrt_m1[]];
    };
    if[x == 0 && sign == 1] {
        return false;
    };
    if[x25519::fe_is_negative[x] != sign] {
        set x = x25519::fe_neg[x];
    };
    set out[0] = Point[x = x, y = yv, z = 1, t = x25519::fe_mul[x, yv]];
    return true;
}

// little-endian bytes as a scalar
func scalar_of[b: slice[u8]] return[Sc] {
    mut v: Sc = 0;
    mut i     = (b.len as i64) - 1;
    limit[i >= 0][i -= 1] {
        set v = (v << 8) | (b[i] as Sc);
    };
    return v;
}

func scalar_to[s: Sc, out: mut slice[u8]] {
    over[i = 0 until 32] {
        set out[i] = ((s >> ((i * 8) as u64)) & 255) as u8;
    };
}

// SHA-512 of the seed: the clamped scalar and the nonce prefix
func expand[seed: slice[u8], h: mut slice[u8]] return[Sc] {
    sha2::sha512[seed, h];
    set h[0]  = h[0] & 248;
    set h[31] = (h[31] & 127) | 64;
    return scalar_of[h[0 until 32]];
}

func public_key[seed: slice[u8], pk: mut slice[u8]] return[i64!error::CryptoError] {
    if[seed.len != 32 || pk.len < 32] {
        return Err[error::CryptoError.InvalidArgument];
    };
    mut h: array[u8, 64];
    expr a = expand[seed, h[..]];
    encode[mul[a, base[]], pk];
    ct::zero[h[..]];
    return Ok[32];
}

func keypair[seed: mut slice[u8], pk: mut slice[u8]] return[i64!error::CryptoError] {
    if[seed.len != 32] {
        return Err[error::CryptoError.InvalidArgument];
    };
    random::fill[seed]?;
    return public_key[seed, pk];
}

func sign[seed: slice[u8], msg: slice[u8], sig: mut slice[u8]] return[i64!error::CryptoError] {
    if[seed.len != 32 || sig.len < 64] {
        return Err[error::CryptoError.InvalidArgument];
    };
    mut h: array[u8, 64];
    expr a = expand[seed, h[..]];
    mut pk: array[u8, 32];
    encode[mul[a, base[]], pk[..]];
    mut s = sha2::sha512_new[];
    s.update[h[32 until 64]];
    s.update[msg];
    mut rh: array[u8, 64];
    s.final[rh[..]];
    expr l = order[];
    expr r = scalar_of[rh[..]] % l;
    encode[mul[r, base[]], sig[0 until 32]];
    s.update[sig[0 until 32]];
    s.update[pk[..]];
    s.update[msg];
    mut kh: array[u8, 64];
    s.final[kh[..]];
    expr k  = scalar_of[kh[..]] % l;
    expr ss = (r + (k * a) % l) % l;
    scalar_to[ss, sig[32 until 64]];
    ct::zero[h[..]];
    ct::zero[rh[..]];
    return Ok[64];
}

func verify[pk: slice[u8], msg: slice[u8], sig: slice[u8]] return[bool] {
    if[pk.len != 32 || sig.len != 64] {
        return false;
    };
    expr l  = order[];
    expr ss = scalar_of[sig[32 until 64]];
    if[ss >= l] {
        return false;
    };
    mut pa: array[Point, 1];
    if[!decode[pk, pa[..]]] {
        return false;
    };
    mut pr: array[Point, 1];
    if[!decode[sig[0 until 32], pr[..]]] {
        return false;
    };
    mut s = sha2::sha512_new[];
    s.update[sig[0 until 32]];
    s.update[pk];
    s.update[msg];
    mut kh: array[u8, 64];
    s.final[kh[..]];
    expr k = scalar_of[kh[..]] % l;
    // [S]B == R + [k]A, compared by encoding
    mut lhs: array[u8, 32];
    mut rhs: array[u8, 32];
    encode[mul[ss, base[]], lhs[..]];
    encode[add[pr[0], mul[k, pa[0]]], rhs[..]];
    return ct::eq[lhs[..], rhs[..]];
}
