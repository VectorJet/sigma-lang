/*
 * std/core/bytes — operations on byte ranges (libsig core; freestanding,
 * no libc: this is what memcpy/memset/memcmp are made of).
 *
 * A range is an address and a length (i64 addresses as in std/mem), or a
 * slice[u8]. copy requires disjoint ranges; move handles overlap (memmove).
 * Bulk operations run eight or sixteen bytes at a time where the target loads
 * unaligned words (amd64, arm64) or the addresses are aligned, and fall back
 * to bytes otherwise, so they are correct for any alignment on every target.
 */

mode[functional];

use[std::core::memory];
use[std::core::integers];

// ---- bulk operations --------------------------------------------------------

// unsafe: integer address parameter 'dst' has no typed provenance
internal isolated @unsafe func fill[dst: i64, v: u8, n: i64] {
    mut i: i64 = 0;
    if[(UNALIGNED || memory::is_aligned[dst, 8]) && n >= 8] {
        mut w: i64 = v as i64;
        set w      = w | (w << 8);
        set w      = w | (w << 16);
        set w      = w | (w << 32);
        limit[i +% 8 <= n][i = i +% 8] {
            memory::store_i64[dst +% i, w];
        };
    };
    limit[i < n][i = i +% 1] {
        memory::store_u8[dst +% i, v];
    };
}

// an n-byte load at any address is one instruction (x86-64 and arm64);
// elsewhere an unaligned word may trap or be emulated
const UNALIGNED: bool = @ctx[].target == "amd64" || @ctx[].target == "arm64";

// unsafe: integer address parameter 'at' has no typed provenance
private isolated @unsafe func load_u32[at: i64] return[u32] {
    return deref[memory::raw_at[at], u32];
}

// unsafe: integer address parameter 'at' has no typed provenance
private isolated @unsafe func load_u64[at: i64] return[u64] {
    return deref[memory::raw_at[at], u64];
}

// n bytes, 0 < n: the last 16, 8, 4 or 1 are read before anything is
// written and overlap what the loop copies, so no size needs a byte loop.
// dst may overlap src from below (move relies on it)
private isolated @unsafe func copy_wide[dst: i64, src: i64, n: i64] {
    if[n >= 16] {
        // pairs of words, not vectors: sigc run --interp has no vectors
        expr last  = n -% 16;
        expr lo    = memory::load_i64[src +% last];
        expr hi    = memory::load_i64[src +% last +% 8];
        mut i: i64 = 0;
        limit[i < last][i = i +% 16] {
            expr a = memory::load_i64[src +% i];
            expr b = memory::load_i64[src +% i +% 8];
            memory::store_i64[dst +% i, a];
            memory::store_i64[dst +% i +% 8, b];
        };
        memory::store_i64[dst +% last, lo];
        memory::store_i64[dst +% last +% 8, hi];
        return;
    };
    if[n >= 8] {
        expr head = memory::load_i64[src];
        expr tail = memory::load_i64[src +% n -% 8];
        memory::store_i64[dst, head];
        memory::store_i64[dst +% n -% 8, tail];
        return;
    };
    if[n >= 4] {
        expr head                                     = load_u32[src];
        expr tail                                     = load_u32[src +% n -% 4];
        set deref[memory::raw_at[dst], u32]           = head;
        set deref[memory::raw_at[dst +% n -% 4], u32] = tail;
        return;
    };
    expr head = memory::load_u8[src];
    expr mid  = memory::load_u8[src +% (n >> 1)];
    expr tail = memory::load_u8[src +% n -% 1];
    memory::store_u8[dst, head];
    memory::store_u8[dst +% (n >> 1), mid];
    memory::store_u8[dst +% n -% 1, tail];
}

// dst and src must not overlap
// unsafe: integer address parameter 'dst' has no typed provenance
internal isolated @unsafe func copy[dst: i64, src: i64, n: i64] {
    if[UNALIGNED] {
        if[n > 0] {
            copy_wide[dst, src, n];
        };
        return;
    };
    mut i: i64 = 0;
    if[memory::is_aligned[dst | src, 8]] {
        limit[i +% 8 <= n][i = i +% 8] {
            memory::store_i64[dst +% i, memory::load_i64[src +% i]];
        };
    };
    limit[i < n][i = i +% 1] {
        memory::store_u8[dst +% i, memory::load_u8[src +% i]];
    };
}

// any overlap
// unsafe: integer address parameter 'dst' has no typed provenance
internal isolated @unsafe func move[dst: i64, src: i64, n: i64] {
    if[dst <= src || dst >= src +% n] {
        copy[dst, src, n];
        return;
    };
    mut i = n;
    if[UNALIGNED] {
        limit[i >= 8] {
            set i = i -% 8;
            memory::store_i64[dst +% i, memory::load_i64[src +% i]];
        };
    };
    limit[i > 0] {
        set i = i -% 1;
        memory::store_u8[dst +% i, memory::load_u8[src +% i]];
    };
}

// <0, 0, >0 as a is below, equal to, above b (first differing byte, unsigned)
// unsafe: integer address parameters: the range [addr, addr+n) must be valid memory
internal isolated @unsafe func compare[a: i64, b: i64, n: i64] return[i64] {
    mut i: i64 = 0;
    if[UNALIGNED] {
        limit[i +% 8 <= n && load_u64[a +% i] == load_u64[b +% i]][i = i +% 8] {
        };
    };
    limit[i < n][i = i +% 1] {
        expr x = memory::load_u8[a +% i] as i64;
        expr y = memory::load_u8[b +% i] as i64;
        if[x != y] {
            return x - y;
        };
    };
    return 0;
}

// unsafe: integer address parameters: the range [addr, addr+n) must be valid memory
internal isolated @unsafe func equal[a: i64, b: i64, n: i64] return[bool] {
    if[!UNALIGNED] {
        return compare[a, b, n] == 0;
    };
    // the last word overlaps the one before it
    if[n >= 8] {
        expr last  = n -% 8;
        mut i: i64 = 0;
        limit[i < last][i = i +% 8] {
            if[load_u64[a +% i] != load_u64[b +% i]] {
                return false;
            };
        };
        return load_u64[a +% last] == load_u64[b +% last];
    };
    if[n >= 4] {
        return load_u32[a] == load_u32[b] && load_u32[a +% n -% 4] == load_u32[b +% n -% 4];
    };
    mut i: i64 = 0;
    limit[i < n][i = i +% 1] {
        if[memory::load_u8[a +% i] != memory::load_u8[b +% i]] {
            return false;
        };
    };
    return true;
}

// unsafe: integer address parameters: the range [addr, addr+n) must be valid memory
internal isolated @unsafe func is_zero[a: i64, n: i64] return[bool] {
    mut i: i64 = 0;
    if[UNALIGNED] {
        limit[i +% 8 <= n && load_u64[a +% i] == 0][i = i +% 8] {
        };
    };
    limit[i < n][i = i +% 1] {
        if[memory::load_u8[a +% i] != 0] {
            return false;
        };
    };
    return true;
}

const ONES: u64  = 72340172838076673;   // 0x01 in every byte
const HIGHS: u64 = 9259542123273814144; // 0x80 in every byte

// first / last index of v in the n bytes at a, or -1
// unsafe: returns or consumes a raw address/handle into the object's storage
internal isolated @unsafe func find[a: i64, n: i64, v: u8] return[i64] {
    mut i: i64 = 0;
    if[UNALIGNED] {
        // eight bytes at a time: the lowest high bit of zeros is the first
        // byte equal to v (both targets are little endian)
        expr each = (v as u64) *% ONES;
        limit[i +% 8 <= n][i = i +% 8] {
            expr x     = load_u64[a +% i] ^^ each;
            expr zeros = (x -% ONES) & ~x & HIGHS;
            if[zeros != 0] {
                return i +% (integers::ctz[zeros] >> 3);
            };
        };
    };
    limit[i < n][i = i +% 1] {
        if[memory::load_u8[a +% i] == v] {
            return i;
        };
    };
    return 0 - 1;
}

// the high bit of each byte of word that is v or w (each: that byte in all
// eight); exact up to the first
private isolated func either_hits[word: u64, each_v: u64, each_w: u64] return[u64] {
    expr x = word ^^ each_v;
    expr y = word ^^ each_w;
    return (((x -% ONES) & ~x) | ((y -% ONES) & ~y)) & HIGHS;
}

// the high bit of each byte of word that is v or w, exact in every byte
internal isolated func each_hit[word: u64, each_v: u64, each_w: u64] return[u64] {
    // adding 127 to seven bits carries into the eighth unless they are all 0
    expr low = ~HIGHS;
    expr x   = word ^^ each_v;
    expr y   = word ^^ each_w;
    return ~((((x & low) +% low) | x) & (((y & low) +% low) | y)) & HIGHS;
}

// v in all eight bytes
internal isolated func in_each[v: u8] return[u64] {
    return (v as u64) *% ONES;
}

// first index of v or w in the n bytes at a, or n; the bytes before it are
// copied to dst on the way
// unsafe: the ranges [a, a+n) and [dst, dst+n) must be valid memory; bytes of the second past the result may be written
internal isolated @unsafe func copy_until[dst: i64, a: i64, n: i64, v: u8, w: u8] return[i64] {
    mut i: i64 = 0;
    if[UNALIGNED] {
        expr each_v = (v as u64) *% ONES;
        expr each_w = (w as u64) *% ONES;
        limit[i +% 8 <= n][i = i +% 8] {
            expr word = load_u64[a +% i];
            expr hits = either_hits[word, each_v, each_w];
            memory::store_i64[dst +% i, word as[truncate, i64]];
            if[hits != 0] {
                return i +% (integers::ctz[hits] >> 3);
            };
        };
    };
    limit[i < n][i = i +% 1] {
        expr c = memory::load_u8[a +% i];
        if[c == v || c == w] {
            return i;
        };
        memory::store_u8[dst +% i, c];
    };
    return n;
}

// first index in the n bytes at a of a control character, a backslash or
// quote (what a quoted string escapes), or n; the bytes before it are copied
// to dst on the way
// unsafe: the ranges [a, a+n) and [dst, dst+n) must be valid memory; bytes of the second past the result may be written
internal isolated @unsafe func copy_until_escaped[dst: i64, a: i64, n: i64, quote: u8] return[i64] {
    mut i: i64 = 0;
    if[UNALIGNED] {
        expr each = (quote as u64) *% ONES;
        limit[i +% 8 <= n][i = i +% 8] {
            expr word  = load_u64[a +% i];
            expr below = (word -% 32 *% ONES) & ~word & HIGHS;
            expr hits  = below | either_hits[word, each, 92 *% ONES] | either_hits[word, 127 *% ONES, 127 *% ONES];
            memory::store_i64[dst +% i, word as[truncate, i64]];
            if[hits != 0] {
                return i +% (integers::ctz[hits] >> 3);
            };
        };
    };
    limit[i < n][i = i +% 1] {
        expr c = memory::load_u8[a +% i];
        if[c < 32 || c == quote || c == 92 || c == 127] {
            return i;
        };
        memory::store_u8[dst +% i, c];
    };
    return n;
}

// unsafe: integer address parameters: the range [addr, addr+n) must be valid memory
internal isolated @unsafe func rfind[a: i64, n: i64, v: u8] return[i64] {
    mut i = n;
    limit[i > 0] {
        set i = i -% 1;
        if[memory::load_u8[a +% i] == v] {
            return i;
        };
    };
    return 0 - 1;
}

// ---- fixed-width integers in byte order (any alignment) -----------------------

// Slice-based network/file codecs. Unlike the address forms below, these
// retain slice bounds checking and can be shared by protocol implementations.
func read_be16_at[buf: slice[u8], at: i64] return[i64] {
    return ((buf[at] as i64) << 8) | (buf[at + 1] as i64);
}

func read_be32_at[buf: slice[u8], at: i64] return[i64] {
    return ((buf[at] as i64) << 24) | ((buf[at + 1] as i64) << 16) |
        ((buf[at + 2] as i64) << 8) | (buf[at + 3] as i64);
}

func write_be16_at[buf: mut slice[u8], at: i64, v: i64] {
    set buf[at]     = ((v >> 8) & 255) as u8;
    set buf[at + 1] = (v & 255) as u8;
}

func write_be32_at[buf: mut slice[u8], at: i64, v: i64] {
    set buf[at]     = ((v >> 24) & 255) as u8;
    set buf[at + 1] = ((v >> 16) & 255) as u8;
    set buf[at + 2] = ((v >> 8) & 255) as u8;
    set buf[at + 3] = (v & 255) as u8;
}

// unsafe: integer address parameters: the range [addr, addr+n) must be valid memory
internal isolated @unsafe func read_le16[a: i64] return[u16] {
    return ((memory::load_u8[a] as u16) | ((memory::load_u8[a + 1] as u16) << 8));
}

// unsafe: integer address parameters: the range [addr, addr+n) must be valid memory
internal isolated @unsafe func read_be16[a: i64] return[u16] {
    return (((memory::load_u8[a] as u16) << 8) | (memory::load_u8[a + 1] as u16));
}

// unsafe: integer address parameters: the range [addr, addr+n) must be valid memory
internal isolated @unsafe func read_le32[a: i64] return[u32] {
    mut r: u32 = 0;
    mut i: i64 = 3;
    limit[i >= 0][i -= 1] {
        set r = (r << 8) | (memory::load_u8[a + i] as u32);
    };
    return r;
}

// unsafe: integer address parameters: the range [addr, addr+n) must be valid memory
internal isolated @unsafe func read_be32[a: i64] return[u32] {
    mut r: u32 = 0;
    mut i: i64 = 0;
    limit[i < 4][i += 1] {
        set r = (r << 8) | (memory::load_u8[a + i] as u32);
    };
    return r;
}

// unsafe: integer address parameters: the range [addr, addr+n) must be valid memory
internal isolated @unsafe func read_le64[a: i64] return[u64] {
    mut r: u64 = 0;
    mut i: i64 = 7;
    limit[i >= 0][i -= 1] {
        set r = (r << 8) | (memory::load_u8[a + i] as u64);
    };
    return r;
}

// unsafe: integer address parameters: the range [addr, addr+n) must be valid memory
internal isolated @unsafe func read_be64[a: i64] return[u64] {
    mut r: u64 = 0;
    mut i: i64 = 0;
    limit[i < 8][i += 1] {
        set r = (r << 8) | (memory::load_u8[a + i] as u64);
    };
    return r;
}

// unsafe: integer address parameters: the range [addr, addr+n) must be valid memory
internal isolated @unsafe func write_le16[a: i64, v: u16] {
    memory::store_u8[a, (v & 255) as u8];
    memory::store_u8[a + 1, (v >> 8) as u8];
}

// unsafe: integer address parameters: the range [addr, addr+n) must be valid memory
internal isolated @unsafe func write_be16[a: i64, v: u16] {
    memory::store_u8[a, (v >> 8) as u8];
    memory::store_u8[a + 1, (v & 255) as u8];
}

// unsafe: integer address parameters: the range [addr, addr+n) must be valid memory
internal isolated @unsafe func write_le32[a: i64, v: u32] {
    mut i: i64 = 0;
    limit[i < 4][i += 1] {
        memory::store_u8[a + i, ((v >> ((i * 8) as u32)) & 255) as u8];
    };
}

// unsafe: integer address parameters: the range [addr, addr+n) must be valid memory
internal isolated @unsafe func write_be32[a: i64, v: u32] {
    mut i: i64 = 0;
    limit[i < 4][i += 1] {
        memory::store_u8[a + 3 - i, ((v >> ((i * 8) as u32)) & 255) as u8];
    };
}

// unsafe: integer address parameters: the range [addr, addr+n) must be valid memory
internal isolated @unsafe func write_le64[a: i64, v: u64] {
    mut i: i64 = 0;
    limit[i < 8][i += 1] {
        memory::store_u8[a + i, ((v >> ((i * 8) as u64)) & 255) as u8];
    };
}

// unsafe: integer address parameters: the range [addr, addr+n) must be valid memory
internal isolated @unsafe func write_be64[a: i64, v: u64] {
    mut i: i64 = 0;
    limit[i < 8][i += 1] {
        memory::store_u8[a + 7 - i, ((v >> ((i * 8) as u64)) & 255) as u8];
    };
}

func swap16[v: u16] return[u16] {
    return (v << 8) | (v >> 8);
}

func swap32[v: u32] return[u32] {
    return ((v & 255) << 24) | ((v & 65280) << 8) | ((v >> 8) & 65280) | (v >> 24);
}
