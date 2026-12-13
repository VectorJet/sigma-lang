/*
 * std/crypto/argon2 — Argon2d, Argon2i and Argon2id (RFC 9106, version
 * 0x13), the memory-hard password hash. Argon2id is the default choice
 * (std::crypto::password uses it).
 *
 *   mut tag: array[u8, 32];
 *   expr p = argon2::Params[variant = argon2::Variant.Id, t = 3, m = 65536, lanes = 4];
 *   argon2::hash[p, password, salt, "", "", tag[..], heap::default_allocator[]]?;
 *
 * m is the memory in KiB (at least 8 * lanes); t the passes (>= 1); salt at
 * least 8 bytes. The m KiB are allocated from `a`, wiped and returned.
 * Lanes are computed one after another on the calling thread.
 */

mode[functional];

use[std::alloc::allocator];
use[alloc_slice from std::alloc::allocator];
use[free_slice from std::alloc::allocator];
use[std::crypto::bits];
use[std::crypto::blake2];
use[std::crypto::ct];
use[std::crypto::error];

store[enum] Variant {
    D;
    I;
    Id;
}

store Params {
    mut variant: Variant;
    mut t:       i64; // passes
    mut m:       i64; // KiB
    mut lanes:   i64;
}

func variant_code[v: Variant] return[u32] {
    return match v {
        D => 0,
        I => 1,
        Id => 2,
    };
}

func le32b[h: blake2::Blake2b, v: u32] {
    mut b: array[u8, 4];
    bits::put_le32[b[..], 0, v];
    h.update[b[..]];
}

// H' (variable-length hash) of x into out
func hprime[x: slice[u8], out: mut slice[u8]] {
    expr t = out.len as i64;
    mut h  = blake2::blake2b_unkeyed[64];
    if[t <= 64] {
        set h = blake2::blake2b_unkeyed[t];
        le32b[h, t as u32];
        h.update[x];
        h.final[out];
        return;
    };
    mut v: array[u8, 64];
    le32b[h, t as u32];
    h.update[x];
    h.final[v[..]];
    mut o: i64 = 0;
    limit {
        over[k = 0 until 32] {
            set out[(o as u64) + (k as u64)] = v[k];
        };
        set o += 32;
        expr rest = t - o;
        if[rest <= 64] {
            mut g = blake2::blake2b_unkeyed[rest];
            g.update[v[..]];
            g.final[out[(o as u64) until (t as u64)]];
            ct::zero[v[..]];
            return;
        };
        mut g = blake2::blake2b_unkeyed[64];
        g.update[v[..]];
        g.final[v[..]];
    };
}

func fbla[a: u64, b: u64] return[u64] {
    expr m = ((a & 4294967295) *% (b & 4294967295)) << 1;
    return a +% b +% m;
}

func gb[v: mut slice[u64], a: u64, b: u64, c: u64, d: u64] {
    set v[a] = fbla[v[a], v[b]];
    set v[d] = bits::rotr64[v[d] ^^ v[a], 32];
    set v[c] = fbla[v[c], v[d]];
    set v[b] = bits::rotr64[v[b] ^^ v[c], 24];
    set v[a] = fbla[v[a], v[b]];
    set v[d] = bits::rotr64[v[d] ^^ v[a], 16];
    set v[c] = fbla[v[c], v[d]];
    set v[b] = bits::rotr64[v[b] ^^ v[c], 63];
}

// P on the 16 words of r at idx[0..16]
func perm[r: mut slice[u64], idx: slice[u64]] {
    mut v: array[u64, 16];
    over[i = 0 until 16] {
        set v[i] = r[idx[i]];
    };
    gb[v[..], 0, 4, 8, 12];
    gb[v[..], 1, 5, 9, 13];
    gb[v[..], 2, 6, 10, 14];
    gb[v[..], 3, 7, 11, 15];
    gb[v[..], 0, 5, 10, 15];
    gb[v[..], 1, 6, 11, 12];
    gb[v[..], 2, 7, 8, 13];
    gb[v[..], 3, 4, 9, 14];
    over[i = 0 until 16] {
        set r[idx[i]] = v[i];
    };
}

// out = G(x, y) (xor_into: out ^= G(x, y)); blocks are 128 words
func compress[x: slice[u64], y: slice[u64], out: mut slice[u64], xor_into: bool] {
    mut r: array[u64, 128];
    over[i = 0 until 128] {
        set r[i] = x[i] ^^ y[i];
    };
    mut q = r;
    mut idx: array[u64, 16];
    over[row = 0 until 8] {
        over[k = 0 until 16] {
            set idx[k] = (row * 16 + k) as u64;
        };
        perm[q[..], idx[..]];
    };
    over[col = 0 until 8] {
        over[j = 0 until 8] {
            set idx[2 * j]     = (2 * col + 16 * j) as u64;
            set idx[2 * j + 1] = (2 * col + 16 * j + 1) as u64;
        };
        perm[q[..], idx[..]];
    };
    if[xor_into] {
        over[i = 0 until 128] {
            set out[i] = out[i] ^^ q[i] ^^ r[i];
        };
    } else {
        over[i = 0 until 128] {
            set out[i] = q[i] ^^ r[i];
        };
    };
}

func hash[
    p: Params,
    password: slice[u8],
    salt: slice[u8],
    secret: slice[u8],
    ad: slice[u8],
    out: mut slice[u8],
    a: allocator::allocator,
] return[i64!error::CryptoError] {
    expr lanes = p.lanes;
    if[lanes < 1 || lanes > 16777215 || p.t < 1 || p.m < 8 * lanes || salt.len < 8 || out.len < 4] {
        return Err[error::CryptoError.InvalidArgument];
    };
    expr mm  = 4 * lanes * (p.m / (4 * lanes));
    expr q   = mm / lanes;
    expr seg = q / 4;
    // H0
    mut h = blake2::blake2b_unkeyed[64];
    le32b[h, lanes as u32];
    le32b[h, out.len as u32];
    le32b[h, p.m as u32];
    le32b[h, p.t as u32];
    le32b[h, 19];
    le32b[h, variant_code[p.variant]];
    le32b[h, password.len as u32];
    h.update[password];
    le32b[h, salt.len as u32];
    h.update[salt];
    le32b[h, secret.len as u32];
    h.update[secret];
    le32b[h, ad.len as u32];
    h.update[ad];
    mut h0: array[u8, 72];
    h.final[h0[0 until 64]];
    mut res: i64!error::CryptoError = Err[error::CryptoError.OutOfMemory];
    match alloc_slice[u64][a, mm * 128] {
        Ok[mem] => {
            mut blk: array[u8, 1024];
            over[l = 0 until (lanes as u64)] {
                over[j = 0 until 2] {
                    bits::put_le32[h0[..], 64, j as u32];
                    bits::put_le32[h0[..], 68, l as u32];
                    hprime[h0[..], blk[..]];
                    expr base = ((l as i64) * q + (j as i64)) * 128;
                    over[k = 0 until 128] {
                        set mem[(base as u64) + (k as u64)] = bits::le64[blk[..], (k as i64) * 8];
                    };
                };
            };
            fill[p, mem, mm, q, seg];
            // C = xor of each lane's last block
            mut c: array[u64, 128];
            over[l = 0 until (lanes as u64)] {
                expr base = (((l as i64) * q + q - 1) * 128) as u64;
                over[k = 0 until 128] {
                    set c[k] = c[k] ^^ mem[base + (k as u64)];
                };
            };
            over[k = 0 until 128] {
                bits::put_le64[blk[..], (k as i64) * 8, c[k]];
            };
            hprime[blk[..], out];
            ct::zero[blk[..]];
            over[k = 0 until mem.len] {
                set mem[k] = 0;
            };
            free_slice[a, mem];
            set res = Ok[out.len as i64];
        },
        Err[e] => {},
    };
    ct::zero[h0[..]];
    return res;
}

func fill[p: Params, mem: mut slice[u64], mm: i64, q: i64, seg: i64] {
    expr lanes = p.lanes;
    mut zero: array[u64, 128];
    mut input: array[u64, 128];
    mut ablk: array[u64, 128];
    mut tmp: array[u64, 128];
    mut pass: i64 = 0;
    limit[pass < p.t][pass += 1] {
        mut sl: i64 = 0;
        limit[sl < 4][sl += 1] {
            mut lane: i64 = 0;
            limit[lane < lanes][lane += 1] {
                expr indep = p.variant == Variant.I || (p.variant == Variant.Id && pass == 0 && sl < 2);
                if[indep] {
                    over[k = 0 until 128] {
                        set input[k] = 0;
                    };
                    set input[0] = pass as u64;
                    set input[1] = lane as u64;
                    set input[2] = sl as u64;
                    set input[3] = mm as u64;
                    set input[4] = p.t as u64;
                    set input[5] = variant_code[p.variant] as u64;
                };
                mut start: i64 = 0;
                if[pass == 0 && sl == 0] {
                    set start = 2;
                    if[indep] {
                        next_addresses[input[..], ablk[..], zero[..], tmp[..]];
                    };
                };
                mut i = start;
                limit[i < seg][i += 1] {
                    expr cur = lane * q + sl * seg + i;
                    mut prev = cur - 1;
                    if[cur % q == 0] {
                        set prev = cur + q - 1;
                    };
                    mut rnd: u64 = 0;
                    if[indep] {
                        if[i % 128 == 0] {
                            next_addresses[input[..], ablk[..], zero[..], tmp[..]];
                        };
                        set rnd = ablk[(i % 128) as u64];
                    } else {
                        set rnd = mem[(prev * 128) as u64];
                    };
                    expr j1   = rnd & 4294967295;
                    expr j2   = rnd >> 32;
                    mut rlane = (j2 % (lanes as u64)) as i64;
                    if[pass == 0 && sl == 0] {
                        set rlane = lane;
                    };
                    expr same     = rlane == lane;
                    mut area: i64 = 0;
                    if[pass == 0] {
                        if[same] {
                            set area = sl * seg + i - 1;
                        } else {
                            set area = sl * seg;
                            if[i == 0] {
                                set area -= 1;
                            };
                        };
                    } else {
                        if[same] {
                            set area = q - seg + i - 1;
                        } else {
                            set area = q - seg;
                            if[i == 0] {
                                set area -= 1;
                            };
                        };
                    };
                    expr x      = (j1 *% j1) >> 32;
                    expr y      = ((area as u64) *% x) >> 32;
                    expr zz     = (area as u64) - 1 - y;
                    mut st: u64 = 0;
                    if[pass != 0 && sl != 3] {
                        set st = ((sl + 1) * seg) as u64;
                    };
                    expr ridx = ((st + zz) % (q as u64)) as i64;
                    expr ref  = rlane * q + ridx;
                    expr co   = (cur * 128) as u64;
                    expr po   = (prev * 128) as u64;
                    expr ro   = (ref * 128) as u64;
                    over[k = 0 until 128] {
                        set tmp[k] = mem[ro + (k as u64)];
                    };
                    mut pv: array[u64, 128];
                    over[k = 0 until 128] {
                        set pv[k] = mem[po + (k as u64)];
                    };
                    mut nb: array[u64, 128];
                    if[pass > 0] {
                        over[k = 0 until 128] {
                            set nb[k] = mem[co + (k as u64)];
                        };
                    };
                    compress[pv[..], tmp[..], nb[..], pass > 0];
                    over[k = 0 until 128] {
                        set mem[co + (k as u64)] = nb[k];
                    };
                };
            };
        };
    };
}

func next_addresses[input: mut slice[u64], ablk: mut slice[u64], zero: slice[u64], tmp: mut slice[u64]] {
    set input[6] = input[6] +% 1;
    compress[zero, input, tmp, false];
    compress[zero, tmp, ablk, false];
}
