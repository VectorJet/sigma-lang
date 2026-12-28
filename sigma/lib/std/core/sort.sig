/*
 * std/core/sort — sorting slices in place (libsig core; freestanding,
 * nothing is allocated).
 *
 *   use[std::core::sort];
 *   sort::sort[xs[..]];                       numbers, ascending
 *   sort::sort_by[people[..], younger];       younger[a, b]: a goes before b
 *   sort::sort_stable_by[people[..], spare[..], younger];
 *
 * sort and sort_by are a quicksort that turns to heapsort when its pivots are
 * bad (after Rust's ipnsort), so n elements take O(n log n) steps whatever their order. Elements
 * that compare equal may change places. sort_stable_by leaves them in order,
 * for which it wants half as much room again: a merge sort.
 *
 * `less` must be a strict order: never less[a, a], and less[a, c] if less[a, b]
 * and less[b, c]. With any other the result is unspecified, and an element may
 * be there twice and another not at all; nothing outside the slices is touched.
 */

mode[functional];

use[std::core::bytes];
use[is_nan from std::core::order];
use[ptr_at from std::core::memory];

// so few are sorted by few, in one piece
const FEW: i64 = 32;
// and so few by insertion
const LEAST: i64 = 8;

// What the sorts compare with is a type, so that `<` is part of the loop and
// only a caller's order is a call.
private store natural[T: num] {
    nothing: i64;

    op before[self: natural[T], a: T, b: T] return[bool] { return a < b; }
}

private store asked[T] {
    less: noescape closure[T, T] return[bool];

    op before[self: asked[T], a: T, b: T] return[bool] { return self.less[a, b]; }
}

// Ascending. NaNs, which have no order, come last.
func sort[T: num][s: mut slice[T]] {
    mut n = s.len as i64;
    if[T == float] {
        mut i = 0;
        limit[i < n] {
            if[is_nan[T][s[i]]] {
                set n -= 1;
                swap[T][s, i, n];
            } else {
                set i += 1;
            };
        };
    };
    sort_with[T, natural[T]][s[0 until n], natural[T][nothing = 0]];
}

func sort_by[T][s: mut slice[T], less: noescape closure[T, T] return[bool]] {
    sort_with[T, asked[T]][s, asked[T][less = less]];
}

private func sort_with[T, C: aggregate][s: mut slice[T], by: C] {
    expr n = s.len as i64;
    if[n < 2] { return; };
    // in order already, or backwards
    expr down = by.before[s[1], s[0]];
    mut run   = 2;
    limit[run < n && by.before[s[run], s[run - 1]] == down] { set run += 1; };
    if[run == n] {
        if[down] {
            over[i = 0 until n / 2] { swap[T][s, i, n - 1 - i]; };
        };
        return;
    };
    mut depth = 0;
    limit[(n >> depth) > 0] { set depth += 1; };
    quick[T, C][s, 0, n, depth * 2, by];
}

// Is no element less than the one before it?
func is_sorted_by[T][s: slice[T], less: noescape closure[T, T] return[bool]] return[bool] {
    over[i = 1 until s.len] {
        if[less[s[i], s[i - 1]]] { return false; };
    };
    return true;
}

func is_sorted[T: num][s: slice[T]] return[bool] {
    over[i = 1 until s.len] {
        if[s[i] < s[i - 1]] { return false; };
    };
    return true;
}

private func swap[T][s: mut slice[T], i: i64, j: i64] {
    @unsafe {
        expr a = bitcast[addr[s[i]], i64];
        expr b = bitcast[addr[s[j]], i64];
        expr t = deref[ptr_at[T][a]];
        copy_one[T][a, b];
        set deref[ptr_at[T][b]] = t;
    };
}

// s[from_at until end], 0 <= from_at <= end <= s.len
private func quick[T, C: aggregate][s: mut slice[T], from_at: i64, end: i64, depth: i64, by: C] {
    mut lo   = from_at;
    mut hi   = end;
    mut left = depth;
    limit[hi - lo > FEW] {
        if[left == 0] {
            heap[T, C][s[lo until hi], by];
            return;
        };
        set left -= 1;
        swap[T][s, lo, middle[T, C][s, lo, hi - lo, by]];
        // Nothing here is less than what is before it. If the pivot is not
        // more, all that equal it are the least: gather them, done with them.
        if[lo > 0 && !by.before[s[lo - 1], s[lo]]] {
            set lo = split[T, C][s, lo, hi, true, by] + 1;
            continue;
        };
        expr at = split[T, C][s, lo, hi, false, by];
        // the shorter part first, so that calls nest log n deep
        if[at - lo < hi - at] {
            quick[T, C][s, lo, at, left, by];
            set lo = at + 1;
        } else {
            quick[T, C][s, at + 1, hi, left, by];
            set hi = at;
        };
    };
    few[T, C][s[lo until hi], by];
}

private func median[T, C: aggregate][s: slice[T], a: i64, b: i64, c: i64, by: C] return[i64] {
    expr ab = by.before[s[a], s[b]];
    if[by.before[s[b], s[c]] == ab] { return b; };
    if[by.before[s[a], s[c]] == ab] { return c; };
    return a;
}

// where a middling element of the n from lo on is
private func middle[T, C: aggregate][s: slice[T], lo: i64, n: i64, by: C] return[i64] {
    expr e = n / 8;
    if[n < 128] { return median[T, C][s, lo, lo + e * 4, lo + e * 7, by]; };
    return median[T, C][
        s,
        median[T, C][s, lo, lo + e, lo + e * 2, by],
        median[T, C][s, lo + e * 3, lo + e * 4, lo + e * 5, by],
        median[T, C][s, lo + e * 6, lo + e * 7, lo + n - 1, by],
        by,
    ];
}

/*
 * Around the pivot s[lo]: before it what is less (with `same`, what is not
 * more), after it the rest. Returns where it is.
 *
 * There is no branch on what `by` says, which nobody could predict. Every
 * element is put at q, the end of the first part, and what was there goes
 * where the element before came from; q moves on only if the element belongs.
 */
private func split[T, C: aggregate][
    s: mut slice[T],
    lo: i64,
    hi: i64,
    same: bool,
    by: C,
] return[i64] {
    expr pivot = s[lo];
    mut at     = lo + 1;
    @unsafe {
        // at <= i, and lo < i < hi, which quick has within s
        expr base = bitcast[addr[s[0]], i64];
        expr size = sizeof(T) as i64;
        expr stop = base +% hi *% size;
        mut p     = base +% at *% size;
        mut q     = p;
        // The first is held back, which leaves a gap for what is at q; the
        // gap is then where the next one came from.
        if[p != stop] {
            expr held = deref[ptr_at[T][p]];
            expr last = stop -% size;
            if[same] {
                limit[p != last] {
                    copy_one[T][p, q];
                    set p                   = p +% size;
                    expr x                  = deref[ptr_at[T][p]];
                    set deref[ptr_at[T][q]] = x;
                    set q                   = q +% size *% ((!by.before[pivot, x]) as i64);
                };
            } else {
                limit[last -% p >= 2 *% size] {
                    copy_one[T][p, q];
                    expr x                  = deref[ptr_at[T][p +% size]];
                    set deref[ptr_at[T][q]] = x;
                    set q                   = q +% size *% (by.before[x, pivot] as i64);
                    copy_one[T][p +% size, q];
                    set p                   = p +% 2 *% size;
                    expr y                  = deref[ptr_at[T][p]];
                    set deref[ptr_at[T][q]] = y;
                    set q                   = q +% size *% (by.before[y, pivot] as i64);
                };
                limit[p != last] {
                    copy_one[T][p, q];
                    set p                   = p +% size;
                    expr x                  = deref[ptr_at[T][p]];
                    set deref[ptr_at[T][q]] = x;
                    set q                   = q +% size *% (by.before[x, pivot] as i64);
                };
            };
            copy_one[T][p, q];
            set deref[ptr_at[T][q]] = held;
            if[same] {
                set q = q +% size *% ((!by.before[pivot, held]) as i64);
            } else {
                set q = q +% size *% (by.before[held, pivot] as i64);
            };
        };
        set at = (q -% base) / size;
    };
    swap[T][s, lo, at - 1];
    return at - 1;
}

/*
 * Up to 32: each half into a buffer in order, and back from there merged.
 * As in split, what `by` says picks an address and not a way to go.
 */
private func few[T, C: aggregate][s: mut slice[T], by: C] {
    expr n = s.len as i64;
    if[n < LEAST || n > FEW] {
        insertion[T, C][s, by];
        return;
    };
    // 40 elements: 32, and 8 to make the halves from. Not an array of T, which
    // would have to hold values from the start.
    mut room: array[u64, sizeof(T) * 5 + 1]; // and to begin at a multiple of 16
    @unsafe {
        expr size    = sizeof(T) as i64;
        expr from_at = bitcast[addr[s[0]], i64];
        expr buf     = (bitcast[addr[room[0]], i64] +% 15) & (~15);
        expr half    = n / 2;
        over[k = 0 until 2] {
            expr src  = from_at +% k *% half *% size;
            expr dst  = buf +% k *% half *% size;
            expr all  = half +% k *% (n -% half -% half);
            mut ready = 4;
            if[n >= 16] {
                expr spare = buf +% FEW *% size;
                four[T, C][src, spare, by];
                four[T, C][src +% 4 *% size, spare +% 4 *% size, by];
                merge[T, C][spare, 8, dst, by];
                set ready = 8;
            } else {
                four[T, C][src, dst, by];
            };
            limit[ready < all][ready += 1] {
                // sink, but in place: a call for each takes a tenth more time
                expr x = deref[ptr_at[T][src +% ready *% size]];
                mut at = dst +% ready *% size;
                limit[at != dst && by.before[x, deref[ptr_at[T][at -% size]]]] {
                    copy_one[T][at, at -% size];
                    set at = at -% size;
                };
                set deref[ptr_at[T][at]] = x;
            };
        };
        merge[T, C][buf, n, from_at, by];
    };
}

// one of two addresses, without a branch
private isolated func pick[first: bool, a: i64, b: i64] return[i64] {
    if[first] { return a; };
    return b;
}

// unsafe: a and b must be the addresses of elements
private @unsafe func before_at[T, C: aggregate][a: i64, b: i64, by: C] return[bool] {
    return by.before[deref[ptr_at[T][a]], deref[ptr_at[T][b]]];
}

// unsafe: as before_at, of which the first is written
private @unsafe func copy_one[T][to_at: i64, of_at: i64] {
    set deref[ptr_at[T][to_at]] = deref[ptr_at[T][of_at]];
}

// The four at src, in order, to dst.
// unsafe: both must be addresses of four elements, all of them different
private @unsafe func four[T, C: aggregate][src: i64, dst: i64, by: C] {
    expr size   = sizeof(T) as i64;
    expr second = src +% size;
    expr third  = second +% size;
    expr fourth = third +% size;
    // two pairs, a and b, c and d
    expr ab = before_at[T, C][second, src, by];
    expr cd = before_at[T, C][fourth, third, by];
    expr a  = pick[ab, second, src];
    expr b  = pick[ab, src, second];
    expr c  = pick[cd, fourth, third];
    expr d  = pick[cd, third, fourth];
    // the least and the most of all, and the two that are left
    expr ca   = before_at[T, C][c, a, by];
    expr db   = before_at[T, C][d, b, by];
    expr x    = pick[ca, a, pick[db, c, b]];
    expr y    = pick[db, d, pick[ca, b, c]];
    expr back = before_at[T, C][y, x, by];
    copy_one[T][dst, pick[ca, c, a]];
    copy_one[T][dst +% size, pick[back, y, x]];
    copy_one[T][dst +% 2 *% size, pick[back, x, y]];
    copy_one[T][dst +% 3 *% size, pick[db, b, d]];
}

/*
 * The n / 2 elements at src and those after them, up to n, each in order:
 * merged to dst, from both ends at once. Every step takes one from either
 * half, so that n / 2 steps never leave them, whatever `by` says.
 * unsafe: src and dst must be addresses of n elements, all of them different
 */
private @unsafe func merge[T, C: aggregate][src: i64, n: i64, dst: i64, by: C] {
    expr size = sizeof(T) as i64;
    expr half = n / 2;
    mut a     = src;
    mut b     = src +% half *% size;
    mut to_at = dst;
    mut y     = b -% size;
    mut z     = src +% (n -% 1) *% size;
    mut end   = dst +% (n -% 1) *% size;
    over[k = 0 until half] {
        expr second = before_at[T, C][b, a, by];
        copy_one[T][to_at, pick[second, b, a]];
        set a      = pick[second, a, a +% size];
        set b      = pick[second, b +% size, b];
        set to_at  = to_at +% size;
        expr first = before_at[T, C][z, y, by];
        copy_one[T][end, pick[first, y, z]];
        set y   = pick[first, y -% size, y];
        set z   = pick[first, z, z -% size];
        set end = end -% size;
    };
    // of an odd number one is left
    if[half +% half != n] { copy_one[T][to_at, pick[a <= y, a, b]]; };
}

// The element at of_at to where it belongs among the n in order at base, those
// after it one up.
// unsafe: base must be the address of n + 1 elements, of_at of one
private @unsafe func sink[T, C: aggregate][base: i64, n: i64, of_at: i64, by: C] {
    expr size = sizeof(T) as i64;
    expr x    = deref[ptr_at[T][of_at]];
    mut at    = base +% n *% size;
    limit[at != base && by.before[x, deref[ptr_at[T][at -% size]]]] {
        copy_one[T][at, at -% size];
        set at = at -% size;
    };
    set deref[ptr_at[T][at]] = x;
}

private func insertion[T, C: aggregate][s: mut slice[T], by: C] {
    @unsafe {
        over[i = 1 until s.len as i64] {
            sink[T, C][bitcast[addr[s[0]], i64], i, bitcast[addr[s[i]], i64], by];
        };
    };
}

private func heap[T, C: aggregate][s: mut slice[T], by: C] {
    expr n = s.len as i64;
    mut i  = n / 2;
    limit[i > 0] {
        set i -= 1;
        sift[T, C][s, i, n, by];
    };
    set i = n;
    limit[i > 1] {
        set i -= 1;
        swap[T][s, 0, i];
        sift[T, C][s, 0, i, by];
    };
}

// s[at] down to where neither of the two under it is more, in a heap of n
private func sift[T, C: aggregate][s: mut slice[T], from_at: i64, n: i64, by: C] {
    @unsafe {
        // from_at < n <= s.len, and under < n
        expr size = sizeof(T) as i64;
        expr base = bitcast[addr[s[0]], i64];
        expr x    = deref[ptr_at[T][base +% from_at *% size]];
        mut at    = from_at;
        limit {
            mut under = at * 2 + 1;
            if[under >= n] { break; };
            if[under + 1 < n && by.before[s[under], s[under + 1]]] { set under += 1; };
            if[!by.before[x, s[under]]] { break; };
            copy_one[T][base +% at *% size, base +% under *% size];
            set at = under;
        };
        set deref[ptr_at[T][base +% at *% size]] = x;
    };
}

// Elements that compare equal stay in the order they had. spare is room for
// half of the elements, rounded down; what it holds does not matter. With
// less room than that the sort takes O(n * n) steps.
func sort_stable_by[T][s: mut slice[T], spare: mut slice[T], less: noescape closure[T, T] return[bool]] {
    expr n = s.len as i64;
    if[n <= 2 * LEAST || (spare.len as i64) < n / 2] {
        insertion[T, asked[T]][s, asked[T][less = less]];
        return;
    };
    expr half = n / 2;
    sort_stable_by[T][s[0 until half], spare, less];
    sort_stable_by[T][s[half until n], spare, less];
    if[!less[s[half], s[half - 1]]] { return; };
    @unsafe {
        expr size = sizeof(T) as i64;
        expr base = bitcast[addr[s[0]], i64];
        expr room = bitcast[addr[spare[0]], i64];
        bytes::copy[room, base, half *% size];
        mut a      = room;                 // the first half, up to a_end
        mut b      = base +% half *% size; // the second, in s up to b_end
        mut to_at  = base;                 // never past b
        expr a_end = room +% half *% size;
        expr b_end = base +% n *% size;
        limit[a != a_end && b != b_end] {
            expr second = before_at[T, asked[T]][b, a, asked[T][less = less]];
            copy_one[T][to_at, pick[second, b, a]];
            set a     = pick[second, a, a +% size];
            set b     = pick[second, b +% size, b];
            set to_at = to_at +% size;
        };
        bytes::copy[to_at, a, a_end -% a];
    };
}
