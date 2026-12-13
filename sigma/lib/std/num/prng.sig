/*
 * std/num/prng — deterministic pseudo-random generators for reproducible
 * algorithms and tests. NOT for secrets: use std::crypto::random for keys.
 *
 *   mut r = prng::new[42];              // xoshiro256** seeded through SplitMix64
 *   expr x = r.next_u64[];
 *   expr d = r.below[6];                // uniform in [0, 6), unbiased
 *   expr f = r.next_f64[];              // [0, 1), 53 bits
 *   r.shuffle_i64[xs[..]];
 *
 * The same seed gives the same sequence on every target. The streams match
 * the reference implementations (Vigna's splitmix64.c / xoshiro256starstar.c,
 * O'Neill's pcg32 with the default increment).
 */
mode[functional];

use[std::core::integers];

// the two's-complement i64 with v's bits
func wrap_i64[v: u64] return[i64] {
    expr low = (v & 0x7FFFFFFFFFFFFFFF) as i64;
    if[(v >> 63) != 0] {
        return low +% (-9223372036854775807 - 1);
    };
    return low;
}

// SplitMix64: a 64-bit state, one add and a finaliser per draw. Also the
// standard way to expand one seed into a larger state.
store splitmix64 {
    mut s: u64;

    op next_u64[self: splitmix64] return[u64] {
        set self.s = self.s +% 0x9E3779B97F4A7C15;
        mut z      = self.s;
        set z      = (z ^^ (z >> 30)) *% 0xBF58476D1CE4E5B9;
        set z      = (z ^^ (z >> 27)) *% 0x94D049BB133111EB;
        return z ^^ (z >> 31);
    }
}

func splitmix64_new[seed: u64] return[splitmix64] {
    return splitmix64[s = seed];
}

private func rotl[x: u64, k: u64] return[u64] {
    return (x << k) | (x >> (64 - k));
}

// xoshiro256**: the default generator; 2^256 - 1 period, passes BigCrush.
store xoshiro256 {
    mut s0: u64;
    mut s1: u64;
    mut s2: u64;
    mut s3: u64;

    op next_u64[self: xoshiro256] return[u64] {
        expr result = rotl[self.s1 *% 5, 7] *% 9;
        expr t      = self.s1 << 17;
        set self.s2 = self.s2 ^^ self.s0;
        set self.s3 = self.s3 ^^ self.s1;
        set self.s1 = self.s1 ^^ self.s2;
        set self.s0 = self.s0 ^^ self.s3;
        set self.s2 = self.s2 ^^ t;
        set self.s3 = rotl[self.s3, 45];
        return result;
    }

    op next_u32[self: xoshiro256] return[u32] {
        return (self.next_u64[] >> 32) as u32;
    }

    // uniform in [0, n) with no modulo bias; n == 0 gives 0
    op below[self: xoshiro256, n: u64] return[u64] {
        if[n == 0] {
            return 0;
        };
        expr threshold = (0 -% n) % n; // 2^64 mod n
        limit {
            expr x = self.next_u64[];
            if[x >= threshold] {
                return x % n;
            };
        };
        return 0;
    }

    // uniform in [lo, hi] (inclusive); lo > hi gives lo
    op range_i64[self: xoshiro256, lo: i64, hi: i64] return[i64] {
        if[lo >= hi] {
            return lo;
        };
        expr span = integers::abs_diff[lo, hi] +% 1;
        if[span == 0] {
            return wrap_i64[self.next_u64[]];
        };
        return lo +% wrap_i64[self.below[span]];
    }

    // [0, 1) with 53 random bits
    op next_f64[self: xoshiro256] return[f64] {
        return ((self.next_u64[] >> 11) as f64) * 0.00000000000000011102230246251565; // 2^-53
    }

    op next_bool[self: xoshiro256] return[bool] {
        return (self.next_u64[] >> 63) != 0;
    }

    op fill[self: xoshiro256, buf: mut slice[u8]] {
        mut i: i64 = 0;
        expr n     = buf.len as i64;
        limit[i < n] {
            mut v = self.next_u64[];
            mut k = 0;
            limit[k < 8 && i < n] {
                set buf[i] = (v & 255) as u8;
                set v      = v >> 8;
                set i += 1;
                set k += 1;
            };
        };
    }

    // Fisher-Yates
    op shuffle_i64[self: xoshiro256, xs: mut slice[i64]] {
        mut i = (xs.len as i64) - 1;
        limit[i > 0] {
            expr j    = self.below[(i + 1) as u64] as i64;
            expr t    = xs[i];
            set xs[i] = xs[j];
            set xs[j] = t;
            set i -= 1;
        };
    }

    // advance 2^128 draws: 2^128 non-overlapping streams for parallel work
    op jump[self: xoshiro256] {
        expr j: array[u64, 4] = [0x180EC6D33CFD0ABA, 0xD5A61266F0C9392C, 0xA9582618E03FC9AA, 0x39ABDC4529B1661C];
        mut a: u64            = 0;
        mut b: u64            = 0;
        mut c: u64            = 0;
        mut d: u64            = 0;
        over[i = 0 until 4] {
            over[bit = 0 until 64] {
                if[(j[i] & ((1 as u64) << (bit as u64))) != 0] {
                    set a = a ^^ self.s0;
                    set b = b ^^ self.s1;
                    set c = c ^^ self.s2;
                    set d = d ^^ self.s3;
                };
                self.next_u64[];
            };
        };
        set self.s0 = a;
        set self.s1 = b;
        set self.s2 = c;
        set self.s3 = d;
    }
}

// xoshiro256** with its state expanded from seed by SplitMix64
func new[seed: u64] return[xoshiro256] {
    mut sm = splitmix64_new[seed];
    expr a = sm.next_u64[];
    expr b = sm.next_u64[];
    expr c = sm.next_u64[];
    expr d = sm.next_u64[];
    return xoshiro256[s0 = a, s1 = b, s2 = c, s3 = d];
}

// xoshiro256** from an explicit state (not all zero)
func from_state[a: u64, b: u64, c: u64, d: u64] return[xoshiro256] {
    return xoshiro256[s0 = a, s1 = b, s2 = c, s3 = d];
}

// PCG32 (XSH RR 64/32): small state, 32-bit output, selectable stream
store pcg32 {
    mut state: u64;
    mut inc:   u64;

    op next_u32[self: pcg32] return[u32] {
        expr old       = self.state;
        set self.state = old *% 6364136223846793005 +% self.inc;
        expr xs        = ((((old >> 18) ^^ old) >> 27) & 0xFFFFFFFF) as u32;
        expr rot       = (old >> 59) as u32;
        return (xs >> rot) | (xs << ((0 -% rot) & 31));
    }
}

// pcg32_srandom_r(seed, seq)
func pcg32_new[seed: u64, seq: u64] return[pcg32] {
    mut p = pcg32[state = 0, inc = (seq << 1) | 1];
    p.next_u32[];
    set p.state = p.state +% seed;
    p.next_u32[];
    return p;
}
