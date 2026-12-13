/*
 * std/crypto/bits — word loads, stores and rotations shared by the crypto
 * modules (big- and little-endian views of byte slices). Indices are byte
 * offsets; callers keep them in range (out of range is a bounds error, not
 * a silent read).
 */

mode[functional];

func rotr32[x: u32, n: u32] return[u32] {
    return (x >> n) | (x << (32 - n));
}

@profile[constant_time, no_alloc, no_panic, bounded_stack]
func rotl32[x: u32, n: u32] return[u32] {
    return (x << (n & 31)) | (x >> ((32 -% n) & 31));
}

func rotr64[x: u64, n: u64] return[u64] {
    return (x >> n) | (x << (64 - n));
}

func rotl64[x: u64, n: u64] return[u64] {
    return (x << n) | (x >> (64 - n));
}

func be32[b: slice[u8], at: i64] return[u32] {
    return ((b[at] as u32) << 24) | ((b[at + 1] as u32) << 16) | ((b[at + 2] as u32) << 8) | (b[at + 3] as u32);
}

func le32[b: slice[u8], at: i64] return[u32] {
    return ((b[at + 3] as u32) << 24) | ((b[at + 2] as u32) << 16) | ((b[at + 1] as u32) << 8) | (b[at] as u32);
}

func be64[b: slice[u8], at: i64] return[u64] {
    return ((be32[b, at] as u64) << 32) | (be32[b, at + 4] as u64);
}

func le64[b: slice[u8], at: i64] return[u64] {
    return ((le32[b, at + 4] as u64) << 32) | (le32[b, at] as u64);
}

func put_be32[b: mut slice[u8], at: i64, v: u32] {
    set b[at]     = (v >> 24) as u8;
    set b[at + 1] = ((v >> 16) & 255) as u8;
    set b[at + 2] = ((v >> 8) & 255) as u8;
    set b[at + 3] = (v & 255) as u8;
}

func put_le32[b: mut slice[u8], at: i64, v: u32] {
    set b[at]     = (v & 255) as u8;
    set b[at + 1] = ((v >> 8) & 255) as u8;
    set b[at + 2] = ((v >> 16) & 255) as u8;
    set b[at + 3] = (v >> 24) as u8;
}

func put_be64[b: mut slice[u8], at: i64, v: u64] {
    put_be32[b, at, (v >> 32) as u32];
    put_be32[b, at + 4, (v & 4294967295) as u32];
}

func put_le64[b: mut slice[u8], at: i64, v: u64] {
    put_le32[b, at, (v & 4294967295) as u32];
    put_le32[b, at + 4, (v >> 32) as u32];
}
