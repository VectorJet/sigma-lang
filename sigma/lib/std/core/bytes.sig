/*
 * std/core/bytes — operations on byte ranges (libsig core; freestanding,
 * no libc: this is what memcpy/memset/memcmp are made of).
 *
 * A range is an address and a length (i64 addresses as in std/mem), or a
 * slice[u8]. copy requires disjoint ranges; move handles overlap (memmove).
 * Bulk operations run eight bytes at a time when the addresses allow it and
 * fall back to bytes otherwise, so they are correct for any alignment on
 * every target.
 */

mode[functional];

use[std::core::memory];

// ---- bulk operations --------------------------------------------------------

// unsafe: integer address parameter 'dst' has no typed provenance
internal isolated @unsafe func fill[dst: i64, v: u8, n: i64] {
    mut i: i64 = 0;
    if[memory::is_aligned[dst, 8] && n >= 8] {
        mut w: i64 = v as i64;
        set w      = w | (w << 8);
        set w      = w | (w << 16);
        set w      = w | (w << 32);
        limit[i + 8 <= n][i += 8] {
            memory::store_i64[dst + i, w];
        };
    };
    limit[i < n][i += 1] {
        memory::store_u8[dst + i, v];
    };
}

// dst and src must not overlap
// unsafe: integer address parameter 'dst' has no typed provenance
internal isolated @unsafe func copy[dst: i64, src: i64, n: i64] {
    mut i: i64 = 0;
    if[memory::is_aligned[dst | src, 8]] {
        limit[i + 8 <= n][i += 8] {
            memory::store_i64[dst + i, memory::load_i64[src + i]];
        };
    };
    limit[i < n][i += 1] {
        memory::store_u8[dst + i, memory::load_u8[src + i]];
    };
}

// any overlap
// unsafe: integer address parameter 'dst' has no typed provenance
internal isolated @unsafe func move[dst: i64, src: i64, n: i64] {
    if[dst <= src || dst >= src + n] {
        copy[dst, src, n];
        return;
    };
    mut i = n;
    limit[i > 0] {
        set i -= 1;
        memory::store_u8[dst + i, memory::load_u8[src + i]];
    };
}

// <0, 0, >0 as a is below, equal to, above b (first differing byte, unsigned)
// unsafe: integer address parameters: the range [addr, addr+n) must be valid memory
internal isolated @unsafe func compare[a: i64, b: i64, n: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < n][i += 1] {
        expr x = memory::load_u8[a + i] as i64;
        expr y = memory::load_u8[b + i] as i64;
        if[x != y] {
            return x - y;
        };
    };
    return 0;
}

// unsafe: integer address parameters: the range [addr, addr+n) must be valid memory
internal isolated @unsafe func equal[a: i64, b: i64, n: i64] return[bool] {
    return compare[a, b, n] == 0;
}

// unsafe: integer address parameters: the range [addr, addr+n) must be valid memory
internal isolated @unsafe func is_zero[a: i64, n: i64] return[bool] {
    mut i: i64 = 0;
    limit[i < n][i += 1] {
        if[memory::load_u8[a + i] != 0] {
            return false;
        };
    };
    return true;
}

// first / last index of v in the n bytes at a, or -1
// unsafe: returns or consumes a raw address/handle into the object's storage
internal isolated @unsafe func find[a: i64, n: i64, v: u8] return[i64] {
    mut i: i64 = 0;
    limit[i < n][i += 1] {
        if[memory::load_u8[a + i] == v] {
            return i;
        };
    };
    return 0 - 1;
}

// unsafe: integer address parameters: the range [addr, addr+n) must be valid memory
internal isolated @unsafe func rfind[a: i64, n: i64, v: u8] return[i64] {
    mut i = n;
    limit[i > 0] {
        set i -= 1;
        if[memory::load_u8[a + i] == v] {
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
