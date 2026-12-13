/*
 * std/crypto/ct — constant-time helpers. Their running time depends only on
 * the lengths of their arguments, never on the byte values, so they are safe
 * for comparing MACs, tags and password hashes.
 *
 *   ct::eq[tag, expected]          // true when equal (lengths may differ)
 *   ct::zero[key[..]]              // wipe a secret before it goes out of scope
 *
 * Each promises @profile[constant_time] (book 17.9.3): the compiler rejects
 * a branch, index, division or checked arithmetic that depends on an
 * argument's value or on the bytes a slice argument holds.
 */

mode[functional];

use[std::platform::atomic::ops];

// equal contents; a length mismatch returns false at once (lengths are public)
@profile[constant_time, no_alloc]
func eq[a: slice[u8], b: slice[u8]] return[bool] {
    if[a.len != b.len] {
        return false;
    };
    mut d: u8 = 0;
    over[i = 0 until a.len] {
        set d = d | (a[i] ^^ b[i]);
    };
    return is_zero_u8[d];
}

// 1 when v == 0, else 0, without a data-dependent branch
@profile[constant_time, no_alloc, no_panic]
func is_zero_u8[v: u8] return[bool] {
    expr x = v as u32;
    return (((x -% 1) >> 8) & 1) == 1;
}

// all-ones when c, else 0 (for masks)
@profile[constant_time, no_alloc, no_panic]
func mask32[c: bool] return[u32] {
    return 0 -% (c as u32);
}

// a when c, else b
@profile[constant_time, no_alloc, no_panic]
func select32[c: u32, a: u32, b: u32] return[u32] {
    return b ^^ (c & (a ^^ b));
}

// swap a and b element-wise when c is all-ones (c is 0 or all-ones)
@profile[constant_time, no_alloc]
func cswap64[c: u64, a: mut slice[u64], b: mut slice[u64]] {
    over[i = 0 until a.len] {
        expr t   = c & (a[i] ^^ b[i]);
        set a[i] = a[i] ^^ t;
        set b[i] = b[i] ^^ t;
    };
}

// overwrite a secret; the fence keeps the stores from being dropped
@profile[constant_time, no_alloc]
func zero[buf: mut slice[u8]] {
    over[i = 0 until buf.len] {
        set buf[i] = 0;
    };
    ops::fence_seqcst[];
}
