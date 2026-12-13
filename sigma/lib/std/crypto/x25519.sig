/*
 * std/crypto/x25519 — the X25519 Diffie-Hellman function (RFC 7748) on
 * Curve25519: a Montgomery ladder with masked swaps (no secret-dependent
 * branches or indices). The GF(2^255 - 19) arithmetic below (fe_*) is
 * shared with std::crypto::ed25519. It runs on Sigma's wide integers: an
 * element is a u[256] below p, a product a u[512]; reduction folds the
 * bits above 2^255 back in as 19 * hi and ends in a masked subtraction.
 *
 *   mut sk: array[u8, 32];  mut pk: array[u8, 32];
 *   x25519::keypair[sk[..], pk[..]]?;              // random secret key
 *   x25519::shared[sk, their_pk, secret[..]]?;     // WeakKey on an all-zero result
 */

mode[functional];

use[std::crypto::random];
use[std::crypto::ct];
use[std::crypto::error];

const KEY_LEN: i64 = 32;

// ---- GF(2^255 - 19) ----------------------------------------------------------------------------------------------

type Fe   = u[256];
type Wide = u[512];
// reduction works on a 320-bit value (five limbs): sums and folded products
type Acc = u[320];

func fe_p[] return[Fe] {
    return ((1 as Fe) << 255) - 19;
}

// 19 * h by shifts and adds (a wide multiply by a constant costs a full
// limb product)
func times19[h: Acc] return[Acc] {
    return (h << 4) + (h << 1) + h;
}

// a value below 2^300 to its canonical residue
func fe_reduce[x: Acc] return[Fe] {
    expr m = ((1 as Acc) << 255) - 1;
    mut v  = (x & m) + times19[x >> 255];
    set v  = (v & m) + times19[v >> 255];
    // v < 2^255 + 19 * 2: subtract p once if v >= p
    expr t   = v + 19; // v - p + 2^255
    expr ge  = (t >> 255) & 1;
    expr sel = (0 as Acc) -% ge;
    return ((v & (~sel)) | ((t & m) & sel)) as Fe;
}

func fe_add[a: Fe, b: Fe] return[Fe] {
    return fe_reduce[(a as Acc) + (b as Acc)];
}

func fe_sub[a: Fe, b: Fe] return[Fe] {
    return fe_reduce[(a as Acc) + ((fe_p[] as Acc) << 1) - (b as Acc)];
}

func fe_neg[a: Fe] return[Fe] {
    return fe_sub[0, a];
}

func fe_mul[a: Fe, b: Fe] return[Fe] {
    expr x = (a as Wide) * (b as Wide);
    // x < 2^510: fold the top 255 bits once in 320-bit arithmetic
    expr lo = (x & (((1 as Wide) << 255) - 1)) as Acc;
    expr hi = (x >> 255) as Acc;
    return fe_reduce[lo + times19[hi]];
}

func fe_sq[a: Fe] return[Fe] {
    return fe_mul[a, a];
}

func fe_mul_small[a: Fe, k: i64] return[Fe] {
    return fe_reduce[(a as Acc) * (k as Acc)];
}

// a^e for a public exponent e
func fe_pow[a: Fe, e: Fe] return[Fe] {
    mut r: Fe  = 1;
    mut i: i64 = 255;
    limit[i >= 0][i -= 1] {
        set r = fe_sq[r];
        if[((e >> (i as u64)) & 1) == 1] {
            set r = fe_mul[r, a];
        };
    };
    return r;
}

// 1/a (0 for 0)
func fe_inv[a: Fe] return[Fe] {
    return fe_pow[a, fe_p[] - 2];
}

// a when c = 1, b when c = 0
func fe_select[c: u64, a: Fe, b: Fe] return[Fe] {
    expr m = (0 as Fe) -% (c as Fe);
    return b ^^ (m & (a ^^ b));
}

// little-endian 32 bytes; the top bit is ignored (RFC 7748 decodeUCoordinate)
func fe_from_bytes[b: slice[u8]] return[Fe] {
    mut v: Fe  = 0;
    mut i: i64 = 31;
    limit[i >= 0][i -= 1] {
        set v = (v << 8) | (b[i] as Fe);
    };
    set v = v & (((1 as Fe) << 255) - 1);
    return fe_reduce[v as Acc];
}

func fe_to_bytes[a: Fe, out: mut slice[u8]] {
    over[i = 0 until 32] {
        set out[i] = ((a >> ((i * 8) as u64)) & 255) as u8;
    };
}

// four 64-bit limbs, least significant first
func fe_limbs[a: u64, b: u64, c: u64, d: u64] return[Fe] {
    return (a as Fe) | ((b as Fe) << 64) | ((c as Fe) << 128) | ((d as Fe) << 192);
}

func fe_is_negative[a: Fe] return[u64] {
    return (a & 1) as u64;
}

// ---- X25519 --------------------------------------------------------------------------------------------------------

func cswap[swap: u64, a: Fe, b: Fe, out: mut slice[Fe]] {
    expr m     = (0 as Fe) -% (swap as Fe);
    expr d     = m & (a ^^ b);
    set out[0] = a ^^ d;
    set out[1] = b ^^ d;
}

// out = scalar * u (32-byte little-endian encodings)
func scalarmult[scalar: slice[u8], u: slice[u8], out: mut slice[u8]] {
    mut k: array[u8, 32];
    over[i = 0 until 32] {
        set k[i] = scalar[i];
    };
    set k[0]      = k[0] & 248;
    set k[31]     = (k[31] & 127) | 64;
    expr x1       = fe_from_bytes[u];
    mut x2: Fe    = 1;
    mut z2: Fe    = 0;
    mut x3        = x1;
    mut z3: Fe    = 1;
    mut swap: u64 = 0;
    mut pair: array[Fe, 2];
    mut t: i64 = 254;
    limit[t >= 0][t -= 1] {
        expr kt  = ((k[t / 8] >> ((t % 8) as u8)) & 1) as u64;
        set swap = swap ^^ kt;
        cswap[swap, x2, x3, pair[..]];
        set x2 = pair[0];
        set x3 = pair[1];
        cswap[swap, z2, z3, pair[..]];
        set z2   = pair[0];
        set z3   = pair[1];
        set swap = kt;
        expr a   = fe_add[x2, z2];
        expr aa  = fe_sq[a];
        expr b   = fe_sub[x2, z2];
        expr bb  = fe_sq[b];
        expr e   = fe_sub[aa, bb];
        expr c   = fe_add[x3, z3];
        expr d   = fe_sub[x3, z3];
        expr da  = fe_mul[d, a];
        expr cb  = fe_mul[c, b];
        set x3   = fe_sq[fe_add[da, cb]];
        set z3   = fe_mul[x1, fe_sq[fe_sub[da, cb]]];
        set x2   = fe_mul[aa, bb];
        set z2   = fe_mul[e, fe_add[aa, fe_mul_small[e, 121665]]];
    };
    cswap[swap, x2, x3, pair[..]];
    set x2 = pair[0];
    cswap[swap, z2, z3, pair[..]];
    set z2 = pair[0];
    fe_to_bytes[fe_mul[x2, fe_inv[z2]], out];
    ct::zero[k[..]];
}

// the public key for a 32-byte secret key
func public_key[sk: slice[u8], pk: mut slice[u8]] return[i64!error::CryptoError] {
    if[sk.len != 32 || pk.len < 32] {
        return Err[error::CryptoError.InvalidArgument];
    };
    mut base: array[u8, 32];
    set base[0] = 9;
    scalarmult[sk, base[..], pk];
    return Ok[32];
}

func keypair[sk: mut slice[u8], pk: mut slice[u8]] return[i64!error::CryptoError] {
    if[sk.len != 32 || pk.len < 32] {
        return Err[error::CryptoError.InvalidArgument];
    };
    random::fill[sk]?;
    return public_key[sk, pk];
}

// the shared secret; WeakKey when their key is a low-order point
func shared[sk: slice[u8], their: slice[u8], out: mut slice[u8]] return[i64!error::CryptoError] {
    if[sk.len != 32 || their.len != 32 || out.len < 32] {
        return Err[error::CryptoError.InvalidArgument];
    };
    scalarmult[sk, their, out];
    mut z: array[u8, 32];
    if[ct::eq[out[0 until 32], z[..]]] {
        return Err[error::CryptoError.WeakKey];
    };
    return Ok[32];
}
