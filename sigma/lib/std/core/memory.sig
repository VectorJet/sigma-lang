/*
 * std/core/memory — address and alignment arithmetic, and typed access to
 * raw addresses (libsig core; freestanding: no OS, no allocator).
 *
 * Addresses are i64, as in std/mem and std/alloc. Everything here that
 * dereferences is unsafe; the arithmetic is safe. Alignments are powers of
 * two (is_pow2 checks; the other functions assume it).
 */

mode[functional];

pure func is_pow2[n: i64] return[bool] {
    return n > 0 && (n & (n - 1)) == 0;
}

// round up / down to a multiple of align
pure func align_up[n: i64, align: i64] return[i64] {
    return (n + align - 1) & (0 - align);
}

pure func align_down[n: i64, align: i64] return[i64] {
    return n & (0 - align);
}

pure func is_aligned[n: i64, align: i64] return[bool] {
    return (n & (align - 1)) == 0;
}

// bytes to add to n to reach align
pure func padding_for[n: i64, align: i64] return[i64] {
    return align_up[n, align] - n;
}

// floor(log2 n) for n > 0; -1 for n <= 0
pure func log2_floor[n: i64] return[i64] {
    if[n <= 0] {
        return 0 - 1;
    };
    mut v      = n;
    mut r: i64 = 0;
    limit[v > 1] {
        set v = v >> 1;
        set r += 1;
    };
    return r;
}

// the smallest power of two >= n (1 for n <= 1)
pure func next_pow2[n: i64] return[i64] {
    mut p: i64 = 1;
    limit[p < n] {
        set p = p << 1;
    };
    return p;
}

// do [a, a+alen) and [b, b+blen) share a byte?
pure func overlaps[a: i64, alen: i64, b: i64, blen: i64] return[bool] {
    return a < b + blen && b < a + alen;
}

/*
 * the unsigned integer with a pointer's width on the target: u64 on the
 * 64-bit targets, u32 on arm32. Addresses in libsig are i64, so converting
 * between the two is where pointer width has to be honored: bitcast alone
 * needs matching sizes and would reject i64 <-> rawptr on arm32.
 */
type Address = int[0, @ctx[].ptr_bytes * 8];

// the integer address (i64, the libsig convention) of a pointer.
// unsafe: reinterprets a pointer as an address, losing its provenance
internal isolated @unsafe func addr_of[p: noescape rawptr] return[i64] {
    return bitcast[bitcast[p, Address] as u64, i64];
}

// a typed pointer to the address at; 0 is the null pointer.
// unsafe: integer address parameter 'at' has no typed provenance
internal isolated @unsafe func ptr_at[T][at: i64] return[ptr[T]] {
    return bitcast[at as[truncate, Address], ptr[T]];
}

// a raw pointer to the address at; 0 is the null pointer.
// unsafe: integer address parameter 'at' has no typed provenance
internal isolated @unsafe func raw_at[at: i64] return[rawptr] {
    return bitcast[at as[truncate, Address], rawptr];
}

// typed loads and stores at an address (any alignment is the caller's
// concern; use bytes::read_* for unaligned wire formats)
// unsafe: integer address parameter 'at' has no typed provenance
internal isolated @unsafe func load_u8[at: i64] return[u8] {
    return deref[raw_at[at], u8];
}

// unsafe: integer address parameter 'at' has no typed provenance
internal isolated @unsafe func load_i64[at: i64] return[i64] {
    return deref[raw_at[at], i64];
}

// unsafe: integer address parameter 'at' has no typed provenance
internal isolated @unsafe func store_u8[at: i64, v: u8] {
    set deref[raw_at[at], u8] = v;
}

// unsafe: integer address parameter 'at' has no typed provenance
internal isolated @unsafe func store_i64[at: i64, v: i64] {
    set deref[raw_at[at], i64] = v;
}

// unsafe: integer address parameters: the addresses must be valid, aligned memory
internal isolated @unsafe func swap_i64[a: i64, b: i64] {
    expr t = load_i64[a];
    store_i64[a, load_i64[b]];
    store_i64[b, t];
}
