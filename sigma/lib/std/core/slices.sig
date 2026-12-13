/*
 * std/core/slices — generic operations on slice[T] (libsig core;
 * freestanding, no allocation: slices describe access, never ownership).
 *
 * The compiler does not yet infer T through a slice[T] parameter, so call
 * these with the element type explicit and the name imported selectively:
 *   use[index_of from std::core::slices];   index_of[i64][xs, 8]
 * (a module-qualified generic call, slices::index_of[...], fails with S047).
 *
 * Indices are i64 (-1 means "not found"). Writing functions take
 * `mut slice[T]`. copy requires that the two slices do not overlap.
 */

mode[functional];

// number of elements
func len[T][s: slice[T]] return[i64] {
    return s.len as i64;
}

func is_empty[T][s: slice[T]] return[bool] {
    return s.len == 0;
}

func fill[T][dst: mut slice[T], v: T] {
    over[i = 0 until dst.len] {
        set dst[i] = v;
    };
}

// copy the first min(dst.len, src.len) elements; returns how many
func copy[T][dst: mut slice[T], src: slice[T]] return[i64] {
    mut n = dst.len as i64;
    if[(src.len as i64) < n] {
        set n = src.len as i64;
    };
    mut i: i64 = 0;
    limit[i < n][i += 1] {
        set dst[i] = src[i];
    };
    return n;
}

func equal[T][a: slice[T], b: slice[T]] return[bool] {
    if[a.len != b.len] {
        return false;
    };
    over[i = 0 until a.len] {
        if[a[i] != b[i]] {
            return false;
        };
    };
    return true;
}

// first / last index of v, or -1
func index_of[T][s: slice[T], v: T] return[i64] {
    mut i: i64 = 0;
    limit[i < (s.len as i64)][i += 1] {
        if[s[i] == v] {
            return i;
        };
    };
    return 0 - 1;
}

func last_index_of[T][s: slice[T], v: T] return[i64] {
    mut i = s.len as i64;
    limit[i > 0] {
        set i -= 1;
        if[s[i] == v] {
            return i;
        };
    };
    return 0 - 1;
}

func contains[T][s: slice[T], v: T] return[bool] {
    return index_of[T][s, v] >= 0;
}

func count[T][s: slice[T], v: T] return[i64] {
    mut n: i64 = 0;
    over[i = 0 until s.len] {
        if[s[i] == v] {
            set n += 1;
        };
    };
    return n;
}

func swap_at[T][s: mut slice[T], i: i64, j: i64] {
    expr t   = s[i];
    set s[i] = s[j];
    set s[j] = t;
}

func flip[T][s: mut slice[T]] {
    mut i: i64 = 0;
    mut j      = (s.len as i64) - 1;
    limit[i < j][i += 1] {
        swap_at[T][s, i, j];
        set j -= 1;
    };
}

// does s begin / end with prefix / suffix?
func starts_with[T][s: slice[T], prefix: slice[T]] return[bool] {
    if[prefix.len > s.len] {
        return false;
    };
    return equal[T][s[0 until prefix.len], prefix];
}

func ends_with[T][s: slice[T], suffix: slice[T]] return[bool] {
    if[suffix.len > s.len] {
        return false;
    };
    return equal[T][s[(s.len - suffix.len) until s.len], suffix];
}

// first index at which needle occurs in s, or -1 (empty needle: 0)
func find[T][s: slice[T], needle: slice[T]] return[i64] {
    if[needle.len == 0] {
        return 0;
    };
    if[needle.len > s.len] {
        return 0 - 1;
    };
    mut i: i64 = 0;
    expr last  = (s.len as i64) - (needle.len as i64);
    limit[i <= last][i += 1] {
        if[equal[T][s[(i as u64) until ((i as u64) + needle.len)], needle]] {
            return i;
        };
    };
    return 0 - 1;
}

// numeric folds over a slice of any num type (book 1.2)
func sum[T: num][s: slice[T]] return[T] {
    mut acc: T = 0;
    over[i = 0 until s.len] {
        set acc += s[i];
    };
    return acc;
}

// smallest / largest element; the slice must not be empty
func min_of[T: num][s: slice[T]] return[T] {
    mut m = s[0];
    over[i = 1 until s.len] {
        if[s[i] < m] {
            set m = s[i];
        };
    };
    return m;
}

func max_of[T: num][s: slice[T]] return[T] {
    mut m = s[0];
    over[i = 1 until s.len] {
        if[s[i] > m] {
            set m = s[i];
        };
    };
    return m;
}

// ---- byte slices ---------------------------------------------------------------------------------

// -1, 0 or 1: the first differing byte decides, then the shorter slice is smaller
func compare_bytes[a: slice[u8], b: slice[u8]] return[i64] {
    mut n = a.len as i64;
    if[(b.len as i64) < n] {
        set n = b.len as i64;
    };
    mut i: i64 = 0;
    limit[i < n][i += 1] {
        if[a[i] != b[i]] {
            if[a[i] < b[i]] {
                return 0 - 1;
            };
            return 1;
        };
    };
    if[a.len == b.len] {
        return 0;
    };
    if[a.len < b.len] {
        return 0 - 1;
    };
    return 1;
}

// every byte is zero
func is_zero_bytes[s: slice[u8]] return[bool] {
    mut i: i64 = 0;
    limit[i < (s.len as i64)][i += 1] {
        if[s[i] != 0] {
            return false;
        };
    };
    return true;
}

// the last index of byte v, or -1
func rfind_byte[s: slice[u8], v: u8] return[i64] {
    mut i = (s.len as i64) - 1;
    limit[i >= 0][i -= 1] {
        if[s[i] == v] {
            return i;
        };
    };
    return 0 - 1;
}
