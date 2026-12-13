/*
 * std/core/endian — fixed-width integers in byte order, over byte slices
 * (libsig core). Every access is bounds-checked: reading or writing past the
 * end of the slice is Err[OutOfBounds], never memory access outside it. The
 * raw address forms are std::core::bytes (package-internal).
 *
 *   use[read_le32 from std::core::endian];
 *   expr v = read_le32[buf, 4]?;
 */

mode[functional];

use[std::core::errors];

pure func in_range[len: i64, at: i64, n: i64] return[bool] {
    return at >= 0 && n >= 0 && at <= len - n;
}

func read_le[s: slice[u8], at: i64, n: i64] return[u64!errors::CoreError] {
    if[!in_range[s.len as i64, at, n]] {
        return Err[errors::CoreError.OutOfBounds];
    };
    mut r: u64 = 0;
    mut i: i64 = n - 1;
    limit[i >= 0][i -= 1] {
        set r = (r << 8) | (s[at + i] as u64);
    };
    return Ok[r];
}

func read_be[s: slice[u8], at: i64, n: i64] return[u64!errors::CoreError] {
    if[!in_range[s.len as i64, at, n]] {
        return Err[errors::CoreError.OutOfBounds];
    };
    mut r: u64 = 0;
    mut i: i64 = 0;
    limit[i < n][i += 1] {
        set r = (r << 8) | (s[at + i] as u64);
    };
    return Ok[r];
}

func write_le[s: mut slice[u8], at: i64, n: i64, v: u64] return[i64!errors::CoreError] {
    if[!in_range[s.len as i64, at, n]] {
        return Err[errors::CoreError.OutOfBounds];
    };
    mut x      = v;
    mut i: i64 = 0;
    limit[i < n][i += 1] {
        set s[at + i] = (x & 255) as u8;
        set x         = x >> 8;
    };
    return Ok[n];
}

func write_be[s: mut slice[u8], at: i64, n: i64, v: u64] return[i64!errors::CoreError] {
    if[!in_range[s.len as i64, at, n]] {
        return Err[errors::CoreError.OutOfBounds];
    };
    mut x      = v;
    mut i: i64 = n - 1;
    limit[i >= 0][i -= 1] {
        set s[at + i] = (x & 255) as u8;
        set x         = x >> 8;
    };
    return Ok[n];
}

func read_le16[s: slice[u8], at: i64] return[u16!errors::CoreError] {
    expr v = read_le[s, at, 2]?;
    return Ok[v as u16];
}

func write_le16[s: mut slice[u8], at: i64, v: u16] return[i64!errors::CoreError] {
    return write_le[s, at, 2, v as u64];
}

func read_be16[s: slice[u8], at: i64] return[u16!errors::CoreError] {
    expr v = read_be[s, at, 2]?;
    return Ok[v as u16];
}

func write_be16[s: mut slice[u8], at: i64, v: u16] return[i64!errors::CoreError] {
    return write_be[s, at, 2, v as u64];
}

func read_le32[s: slice[u8], at: i64] return[u32!errors::CoreError] {
    expr v = read_le[s, at, 4]?;
    return Ok[v as u32];
}

func write_le32[s: mut slice[u8], at: i64, v: u32] return[i64!errors::CoreError] {
    return write_le[s, at, 4, v as u64];
}

func read_be32[s: slice[u8], at: i64] return[u32!errors::CoreError] {
    expr v = read_be[s, at, 4]?;
    return Ok[v as u32];
}

func write_be32[s: mut slice[u8], at: i64, v: u32] return[i64!errors::CoreError] {
    return write_be[s, at, 4, v as u64];
}

func read_le64[s: slice[u8], at: i64] return[u64!errors::CoreError] {
    expr v = read_le[s, at, 8]?;
    return Ok[v as u64];
}

func write_le64[s: mut slice[u8], at: i64, v: u64] return[i64!errors::CoreError] {
    return write_le[s, at, 8, v];
}

func read_be64[s: slice[u8], at: i64] return[u64!errors::CoreError] {
    expr v = read_be[s, at, 8]?;
    return Ok[v as u64];
}

func write_be64[s: mut slice[u8], at: i64, v: u64] return[i64!errors::CoreError] {
    return write_be[s, at, 8, v];
}
