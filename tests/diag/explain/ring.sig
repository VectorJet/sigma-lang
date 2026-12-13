/*
 * ring — a fixed-capacity ring buffer of bytes.
 */
mode[functional];

// A ring of bytes; pushes past the capacity fail.
store Ring {
    mut buf: array[u8, 64];
    mut len: i64;
    mut cap: i64;
    inv[self.len >= 0 && self.len <= self.cap];

    // Append one byte.
    op push[self: Ring, x: u8] return[bool] {
        return true;
    }
    op count[self: Ring] return[i64] { return self.len; }
}

// Copy n bytes into out.
pre[n > 0 && n <= len[out]]
post[result >= 0 && result <= n]
@profile[no_alloc, no_panic, bounded_stack]
export func fill[n: i64, out: noescape mut slice[u8], r: inout Ring] return[i64] {
    return 0;
}

pre[is_sorted[v] || len[v] < 2]
pre[!is_empty[v]]
pure func median[v: slice[i64]] return[i64] { return 0; }

private func helper[] {}

errset RingError { Full; Empty; }

@profile[constant_time, public[n]]
func ct_eq[a: slice[u8], b: slice[u8], n: i64] return[bool] { return true; }

func take[s: own slice[u8]] {}
