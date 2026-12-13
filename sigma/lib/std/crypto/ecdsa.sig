/*
 * std/crypto/ecdsa — ECDSA over NIST P-256 (FIPS 186-5) with deterministic
 * nonces (RFC 6979), plus the P-256 group operations std::crypto::ecdh
 * uses. Field and scalar arithmetic run on Sigma's wide integers (u[256]
 * values, u[512] products reduced with %); points use the complete
 * projective formulas of Renes, Costello and Batina (a = -3), so adding
 * the identity or a point to itself needs no special case.
 *
 *   mut sk: array[u8, 32];  mut pk: array[u8, 65];
 *   ecdsa::keypair[sk[..], pk[..]]?;            // pk: 0x04 || X || Y (SEC1)
 *   mut sig: array[u8, 64];                       // r || s
 *   ecdsa::sign[hash::Algorithm.Sha256, sk, msg, sig[..]]?;
 *   if[ecdsa::verify[hash::Algorithm.Sha256, pk, msg, sig]] { ... }
 *
 * der::ecdsa_sig_encode / decode convert r || s to and from X.509's DER form.
 * Timing: % on u[512] is a schoolbook division whose time can depend on
 * the operands; treat signing as not hardened against local timing attacks.
 */

mode[functional];

use[std::crypto::hash as digest];
use[std::crypto::hmac];
use[std::crypto::random];
use[std::crypto::ct];
use[std::crypto::error];

type Fe   = u[256];
type Wide = u[512];

store Point {
    mut x: Fe;
    mut y: Fe;
    mut z: Fe;
}

func limbs[a: u64, b: u64, c: u64, d: u64] return[Fe] {
    return (a as Fe) | ((b as Fe) << 64) | ((c as Fe) << 128) | ((d as Fe) << 192);
}

mut G_p: Fe = 0; // p[], built once

func p[] return[Fe] {
    if[G_p == 0] {
        set G_p = p_of[];
    };
    return G_p;
}

func p_of[] return[Fe] {
    return limbs[0xffffffffffffffff, 0x00000000ffffffff, 0x0000000000000000, 0xffffffff00000001];
}

mut G_n: Fe = 0; // n[], built once

func n[] return[Fe] {
    if[G_n == 0] {
        set G_n = n_of[];
    };
    return G_n;
}

func n_of[] return[Fe] {
    return limbs[0xf3b9cac2fc632551, 0xbce6faada7179e84, 0xffffffffffffffff, 0xffffffff00000000];
}

func b[] return[Fe] {
    return limbs[0x3bce3c3e27d2604b, 0x651d06b0cc53b0f6, 0xb3ebbd55769886bc, 0x5ac635d8aa3a93e7];
}

func gen[] return[Point] {
    expr gx = limbs[0xf4a13945d898c296, 0x77037d812deb33a0, 0xf8bce6e563a440f2, 0x6b17d1f2e12c4247];
    expr gy = limbs[0xcbb6406837bf51f5, 0x2bce33576b315ece, 0x8ee7eb4a7c0f9e16, 0x4fe342e2fe1a7f9b];
    return Point[x = gx, y = gy, z = 1];
}

func identity[] return[Point] {
    return Point[x = 0, y = 1, z = 0];
}

// ---- arithmetic mod m ----------------------------------------------------------------------------------------------

func mmul[a: Fe, c: Fe, m: Fe] return[Fe] {
    return (((a as Wide) * (c as Wide)) % (m as Wide)) as Fe;
}

// a, c < m: one subtraction at most, no division
func madd[a: Fe, c: Fe, m: Fe] return[Fe] {
    expr x = (a as Wide) + (c as Wide);
    if[x >= (m as Wide)] {
        return (x - (m as Wide)) as Fe;
    };
    return x as Fe;
}

func msub[a: Fe, c: Fe, m: Fe] return[Fe] {
    if[a >= c] {
        return a - c;
    };
    return m - (c - a);
}

func mpow[a: Fe, e: Fe, m: Fe] return[Fe] {
    mut r: Fe  = 1;
    mut i: i64 = 255;
    limit[i >= 0][i -= 1] {
        set r = mmul[r, r, m];
        if[((e >> (i as u64)) & 1) == 1] {
            set r = mmul[r, a, m];
        };
    };
    return r;
}

// 1/a mod prime m (Fermat)
func minv[a: Fe, m: Fe] return[Fe] {
    return mpow[a, m - 2, m];
}

func fmul[a: Fe, c: Fe] return[Fe] { return mmul[a, c, p[]]; }
func fadd[a: Fe, c: Fe] return[Fe] { return madd[a, c, p[]]; }
func fsub[a: Fe, c: Fe] return[Fe] { return msub[a, c, p[]]; }

// ---- points --------------------------------------------------------------------------------------------------------

// complete addition, a = -3 (RCB 2016, algorithm 4)
func add[q1: Point, q2: Point] return[Point] {
    expr bb = b[];
    mut t0  = fmul[q1.x, q2.x];
    mut t1  = fmul[q1.y, q2.y];
    mut t2  = fmul[q1.z, q2.z];
    mut t3  = fadd[q1.x, q1.y];
    mut t4  = fadd[q2.x, q2.y];
    set t3  = fmul[t3, t4];
    set t4  = fadd[t0, t1];
    set t3  = fsub[t3, t4];
    set t4  = fadd[q1.y, q1.z];
    mut x3  = fadd[q2.y, q2.z];
    set t4  = fmul[t4, x3];
    set x3  = fadd[t1, t2];
    set t4  = fsub[t4, x3];
    set x3  = fadd[q1.x, q1.z];
    mut y3  = fadd[q2.x, q2.z];
    set x3  = fmul[x3, y3];
    set y3  = fadd[t0, t2];
    set y3  = fsub[x3, y3];
    mut z3  = fmul[bb, t2];
    set x3  = fsub[y3, z3];
    set z3  = fadd[x3, x3];
    set x3  = fadd[x3, z3];
    set z3  = fsub[t1, x3];
    set x3  = fadd[t1, x3];
    set y3  = fmul[bb, y3];
    set t1  = fadd[t2, t2];
    set t2  = fadd[t1, t2];
    set y3  = fsub[y3, t2];
    set y3  = fsub[y3, t0];
    set t1  = fadd[y3, y3];
    set y3  = fadd[t1, y3];
    set t1  = fadd[t0, t0];
    set t0  = fadd[t1, t0];
    set t0  = fsub[t0, t2];
    set t1  = fmul[t4, y3];
    set t2  = fmul[t0, y3];
    set y3  = fmul[x3, z3];
    set y3  = fadd[y3, t2];
    set x3  = fmul[x3, t3];
    set x3  = fsub[x3, t1];
    set z3  = fmul[z3, t4];
    set t1  = fmul[t3, t0];
    set z3  = fadd[z3, t1];
    return Point[x = x3, y = y3, z = z3];
}

func select_point[c: u64, a: Point, q: Point] return[Point] {
    expr m = (0 as Fe) -% (c as Fe);
    return Point[x = q.x ^^ (m & (a.x ^^ q.x)), y = q.y ^^ (m & (a.y ^^ q.y)), z = q.z ^^ (m & (a.z ^^ q.z))];
}

func mul[k: Fe, q: Point] return[Point] {
    mut r      = identity[];
    mut i: i64 = 255;
    limit[i >= 0][i -= 1] {
        set r  = add[r, r];
        expr s = add[r, q];
        set r  = select_point[((k >> (i as u64)) & 1) as u64, s, r];
    };
    return r;
}

// affine x, y (false for the identity)
func affine[q: Point, out: mut slice[Fe]] return[bool] {
    if[q.z == 0] {
        return false;
    };
    expr zi    = minv[q.z, p[]];
    set out[0] = fmul[q.x, zi];
    set out[1] = fmul[q.y, zi];
    return true;
}

func on_curve[x: Fe, y: Fe] return[bool] {
    if[x >= p[] || y >= p[]] {
        return false;
    };
    // y^2 = x^3 - 3x + b
    expr rhs = fadd[fsub[fmul[fmul[x, x], x], fmul[3, x]], b[]];
    return fmul[y, y] == rhs;
}

// ---- encodings -----------------------------------------------------------------------------------------------------

func be_of[s: slice[u8]] return[Fe] {
    mut v: Fe = 0;
    over[i = 0 until s.len] {
        set v = (v << 8) | (s[i] as Fe);
    };
    return v;
}

func put_be[v: Fe, out: mut slice[u8]] {
    over[i = 0 until 32] {
        set out[31 - i] = ((v >> ((i * 8) as u64)) & 255) as u8;
    };
}

// SEC1 public key: 65 bytes uncompressed (0x04) or 33 compressed (0x02 / 0x03)
func decode_point[pk: slice[u8], out: mut slice[Point]] return[bool] {
    if[pk.len == 65 && pk[0] == 4] {
        expr x = be_of[pk[1 until 33]];
        expr y = be_of[pk[33 until 65]];
        if[!on_curve[x, y]] {
            return false;
        };
        set out[0] = Point[x = x, y = y, z = 1];
        return true;
    };
    if[pk.len == 33 && (pk[0] == 2 || pk[0] == 3)] {
        expr x = be_of[pk[1 until 33]];
        if[x >= p[]] {
            return false;
        };
        expr rhs = fadd[fsub[fmul[fmul[x, x], x], fmul[3, x]], b[]];
        // p = 3 mod 4: sqrt = rhs^((p + 1) / 4)
        mut y = mpow[rhs, (p[] + 1) >> 2, p[]];
        if[fmul[y, y] != rhs] {
            return false;
        };
        if[((y & 1) as u8) != (pk[0] & 1)] {
            set y = fsub[0, y];
        };
        set out[0] = Point[x = x, y = y, z = 1];
        return true;
    };
    return false;
}

func encode_point[q: Point, out: mut slice[u8]] return[bool] {
    mut xy: array[Fe, 2];
    if[!affine[q, xy[..]]] {
        return false;
    };
    set out[0] = 4;
    put_be[xy[0], out[1 until 33]];
    put_be[xy[1], out[33 until 65]];
    return true;
}

// ---- keys ----------------------------------------------------------------------------------------------------------

func valid_scalar[d: Fe] return[bool] {
    return d != 0 && d < n[];
}

// pk (65 bytes, uncompressed) for the 32-byte secret sk
func public_key[sk: slice[u8], pk: mut slice[u8]] return[i64!error::CryptoError] {
    if[sk.len != 32 || pk.len < 65] {
        return Err[error::CryptoError.InvalidArgument];
    };
    expr d = be_of[sk];
    if[!valid_scalar[d]] {
        return Err[error::CryptoError.InvalidArgument];
    };
    encode_point[mul[d, gen[]], pk];
    return Ok[65];
}

func keypair[sk: mut slice[u8], pk: mut slice[u8]] return[i64!error::CryptoError] {
    if[sk.len != 32] {
        return Err[error::CryptoError.InvalidArgument];
    };
    limit {
        random::fill[sk]?;
        if[valid_scalar[be_of[sk]]] {
            break;
        };
    };
    return public_key[sk, pk];
}

// ---- ECDSA ---------------------------------------------------------------------------------------------------------

// the leftmost 256 bits of the digest as an integer (bits2int)
func bits2int[h: slice[u8]] return[Fe] {
    if[h.len > 32] {
        return be_of[h[0 until 32]];
    };
    return be_of[h];
}

// RFC 6979 3.2: k from the secret x and the reduced digest h1 (qlen = 256)
func rfc6979_k[alg: digest::Algorithm, x: Fe, h1: Fe] return[Fe] {
    expr hl = digest::digest_len[alg] as u64;
    mut v: array[u8, 64];
    mut k: array[u8, 64];
    over[i = 0 until hl] {
        set v[i] = 1;
    };
    mut xb: array[u8, 32];
    mut hb: array[u8, 32];
    put_be[x, xb[..]];
    put_be[h1 % n[], hb[..]];
    mut one: array[u8, 1];
    over[round = 0 until 2] {
        set one[0] = round as u8;
        mut m      = hmac::new[alg, k[0 until hl]];
        m.update[v[0 until hl]];
        m.update[one[..]];
        m.update[xb[..]];
        m.update[hb[..]];
        m.final[k[0 until hl]];
        mut m2 = hmac::new[alg, k[0 until hl]];
        m2.update[v[0 until hl]];
        m2.final[v[0 until hl]];
    };
    limit {
        mut t: array[u8, 64];
        mut tl: u64 = 0;
        limit[tl < 32] {
            mut m = hmac::new[alg, k[0 until hl]];
            m.update[v[0 until hl]];
            m.final[v[0 until hl]];
            over[i = 0 until hl] {
                if[tl < 32] {
                    set t[tl] = v[i];
                    set tl += 1;
                };
            };
        };
        expr cand = be_of[t[0 until 32]];
        if[valid_scalar[cand]] {
            ct::zero[k[..]];
            ct::zero[xb[..]];
            return cand;
        };
        mut zero: array[u8, 1];
        mut m = hmac::new[alg, k[0 until hl]];
        m.update[v[0 until hl]];
        m.update[zero[..]];
        m.final[k[0 until hl]];
        mut m2 = hmac::new[alg, k[0 until hl]];
        m2.update[v[0 until hl]];
        m2.final[v[0 until hl]];
    };
    return 1;
}

// sign the digest of msg under alg; sig gets r || s (64 bytes)
func sign[alg: digest::Algorithm, sk: slice[u8], msg: slice[u8], sig: mut slice[u8]] return[i64!error::CryptoError] {
    mut h: array[u8, 64];
    digest::digest[alg, msg, h[..]];
    return sign_digest[alg, sk, h[0 until (digest::digest_len[alg] as u64)], sig];
}

func sign_digest[
    alg: digest::Algorithm,
    sk: slice[u8],
    h: slice[u8],
    sig: mut slice[u8],
] return[i64!error::CryptoError] {
    if[sk.len != 32 || sig.len < 64] {
        return Err[error::CryptoError.InvalidArgument];
    };
    expr d = be_of[sk];
    if[!valid_scalar[d]] {
        return Err[error::CryptoError.InvalidArgument];
    };
    expr nn = n[];
    expr e  = bits2int[h] % nn;
    expr k  = rfc6979_k[alg, d, bits2int[h]];
    mut xy: array[Fe, 2];
    affine[mul[k, gen[]], xy[..]];
    expr r = xy[0] % nn;
    expr s = mmul[minv[k, nn], madd[e, mmul[r, d, nn], nn], nn];
    if[r == 0 || s == 0] {
        return Err[error::CryptoError.InvalidArgument];
    };
    put_be[r, sig[0 until 32]];
    put_be[s, sig[32 until 64]];
    return Ok[64];
}

func verify[alg: digest::Algorithm, pk: slice[u8], msg: slice[u8], sig: slice[u8]] return[bool] {
    mut h: array[u8, 64];
    digest::digest[alg, msg, h[..]];
    return verify_digest[pk, h[0 until (digest::digest_len[alg] as u64)], sig];
}

func verify_digest[pk: slice[u8], h: slice[u8], sig: slice[u8]] return[bool] {
    if[sig.len != 64] {
        return false;
    };
    mut q: array[Point, 1];
    if[!decode_point[pk, q[..]]] {
        return false;
    };
    expr nn = n[];
    expr r  = be_of[sig[0 until 32]];
    expr s  = be_of[sig[32 until 64]];
    if[!valid_scalar[r] || !valid_scalar[s]] {
        return false;
    };
    expr e  = bits2int[h] % nn;
    expr w  = minv[s, nn];
    expr u1 = mmul[e, w, nn];
    expr u2 = mmul[r, w, nn];
    expr pt = add[mul[u1, gen[]], mul[u2, q[0]]];
    mut xy: array[Fe, 2];
    if[!affine[pt, xy[..]]] {
        return false;
    };
    return xy[0] % nn == r;
}
