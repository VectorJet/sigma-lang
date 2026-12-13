/*
 * term/heapbuf — the raw heap blocks term's views keep their records in:
 * allocation, growth (copy, then free the old block), and word / byte /
 * f64 access by address. Views store addresses as i64 and grow by
 * doubling, so none has a fixed capacity.
 */
mode[functional];
use[std::alloc::heap];
use[max from std::core::order];

// a block of at least n bytes (0 when the heap is exhausted)
func alloc[n: i64] return[i64] {
    @unsafe {
        match heap::malloc[max[n, 8]] {
            Ok[p] => { return bitcast[p, i64]; },
            Err[e] => { return 0; },
        };
    }
}

func release[p: i64] {
    @unsafe {
        if[p != 0] { heap::free[bitcast[p, voidptr]]; };
    }
}

// a block of new_n bytes holding the first old_n bytes of p; p is freed
func grow[p: i64, old_n: i64, new_n: i64] return[i64] {
    expr q = alloc[new_n];
    if[q == 0] { return 0; };
    copy[q, p, old_n];
    release[p];
    return q;
}

// the capacity (in units) to grow `cap` to so it holds `need` units
func next_cap[cap: i64, need: i64] return[i64] {
    mut c = max[cap, 16];
    limit[c < need] { set c = c * 2; };
    return c;
}

func copy[dst: i64, src: i64, n: i64] {
    mut i: i64 = 0;
    limit[i + 8 <= n][i += 8] { put[dst + i, 0, word[src + i, 0]]; };
    limit[i < n][i += 1] { put_byte[dst, i, byte_at[src, i]]; };
}

func word[a: i64, i: i64] return[i64] {
    @unsafe { return deref[bitcast[a + i * 8, rawptr], i64]; }
}

func put[a: i64, i: i64, v: i64] {
    @unsafe { set deref[bitcast[a + i * 8, rawptr], i64] = v; }
}

func fword[a: i64, i: i64] return[f64] {
    @unsafe { return deref[bitcast[a + i * 8, rawptr], f64]; }
}

func fput[a: i64, i: i64, v: f64] {
    @unsafe { set deref[bitcast[a + i * 8, rawptr], f64] = v; }
}

func byte_at[a: i64, i: i64] return[i64] {
    @unsafe { return deref[bitcast[a + i, rawptr], u8] as i64; }
}

func put_byte[a: i64, i: i64, v: i64] {
    @unsafe { set deref[bitcast[a + i, rawptr], u8] = v as u8; }
}

// the n bytes at a as a str (valid until the block grows or is freed)
func text_at[a: i64, n: i64] return[str] {
    @unsafe {
        if[n <= 0] { return ""; };
        return view[bitcast[a, ptr[u8]], n] as str;
    }
}
