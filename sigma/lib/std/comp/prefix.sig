/*
 * std/comp/prefix — building prefix (Huffman) codes for the encoders:
 * optimal code lengths under a limit, and canonical codes for them.
 */

mode[functional];

use[raw_at from std::core::memory];

// the largest alphabet lengths[] takes (brotli's insert-and-copy codes)
const MAX_ALPHABET: i64 = 704;

/*
 * Code lengths for the symbols with the given frequencies, none longer than
 * `max_len`. A symbol that does not occur gets 0. The code is complete (it
 * leaves no bit pattern unused) unless only one symbol occurs, which gets
 * length 1. Returns how many symbols occur.
 *
 * 2^max_len must be at least the number of symbols that occur.
 */
func lengths[freqs: slice[u32], max_len: i64, out: mut slice[u8]] return[i64] {
    // frequency << 16 | symbol, ascending
    mut keys: array[u64, 704];
    mut n: i64 = 0;
    over[s = 0 until freqs.len as i64] {
        set out[s] = 0;
        if[freqs[s] != 0] {
            set keys[n] = ((freqs[s] as u64) << 16) | (s as u64);
            set n += 1;
        };
    };
    if[n == 0] { return 0; };
    if[n == 1] {
        set out[(keys[0] & 65535) as i64] = 1;
        return 1;
    };
    mut node: array[u64, 704];
    sort[keys[0 until n], node[0 until n]];

    // Moffat and Katajainen: node[] holds weights, then parents, then depths
    over[i = 0 until n] { set node[i] = keys[i] >> 16; };
    if[n > 704] { halt; };
    // Two are taken for each made, so there are always two left: `root` stays
    // below `next`, and `leaf` at n or below, where it is not looked at.
    @unsafe {
        expr node_at  = bitcast[addr[node[0]], i64];
        mut root: i64 = 0;
        mut leaf: i64 = 0;
        over[next = 0 until n - 1] {
            mut sum: u64 = 0;
            over[k = 0 until 2] {
                expr inner   = raw_at[node_at +% (root << 3)];
                mut is_inner = leaf >= n;
                if[leaf < n && root < next] { set is_inner = deref[
                    inner,
                    u64,
                ] < deref[raw_at[node_at +% (leaf << 3)], u64]; };
                if[is_inner] {
                    set sum               = sum +% deref[inner, u64];
                    set deref[inner, u64] = next as u64;
                    set root              = root +% 1;
                } else {
                    set sum  = sum +% deref[raw_at[node_at +% (leaf << 3)], u64];
                    set leaf = leaf +% 1;
                };
            };
            set deref[raw_at[node_at +% (next << 3)], u64] = sum;
        };
    };
    set node[n - 2] = 0;
    mut i           = n - 3;
    limit[i >= 0] {
        set node[i] = node[node[i] as i64] + 1;
        set i -= 1;
    };
    // internal depths to leaf depths, the rarest symbol deepest
    mut avail: i64 = 1;
    mut depth: i64 = 0;
    mut inner      = n - 2;
    mut at         = n - 1;
    limit[avail > 0] {
        mut used: i64 = 0;
        limit[inner >= 0 && (node[inner] as i64) == depth] {
            set used += 1;
            set inner -= 1;
        };
        limit[avail > used] {
            set node[at] = depth as u64;
            set at -= 1;
            set avail -= 1;
        };
        set avail = 2 * used;
        set depth += 1;
    };

    // Cut the lengths to max_len, which overfills the code; then lengthen the
    // rarest codes that have room until it fits, and hand back what is left.
    expr whole: i64 = 1 << max_len;
    mut taken: i64  = 0;
    over[k = 0 until n] {
        if[(node[k] as i64) > max_len] { set node[k] = max_len as u64; };
        set taken += 1 << (max_len - (node[k] as i64));
    };
    limit[taken > whole] {
        mut k: i64 = 0;
        limit[(node[k] as i64) == max_len] { set k += 1; };
        set node[k] += 1;
        set taken -= 1 << (max_len - (node[k] as i64));
    };
    limit[taken < whole] {
        mut k = n - 1;
        limit[k >= 0] {
            expr more = 1 << (max_len - (node[k] as i64));
            if[node[k] > 1 && more <= whole - taken] {
                set node[k] -= 1;
                set taken += more;
            };
            set k -= 1;
        };
    };
    over[k = 0 until n] {
        set out[(keys[k] & 65535) as i64] = node[k] as u8;
    };
    return n;
}

// a list up to this long is sorted by insertion
private const FEW: i64 = 24;

/*
 * Ascending by frequency; the keys come in the order of their symbols, and
 * stay in it where frequencies are the same. Six bits of the frequency at a
 * time, from the lowest, each time into the other of the two arrays: there is
 * no comparison in it, and so nothing to foresee.
 */
private func sort[a: mut slice[u64], spare: mut slice[u64]] {
    expr n = a.len as i64;
    if[n <= FEW] {
        over[i = 1 until n] {
            expr v = a[i];
            mut j  = i;
            limit[j > 0 && a[j - 1] > v] {
                set a[j] = a[j - 1];
                set j -= 1;
            };
            set a[j] = v;
        };
        return;
    };
    mut all: u64 = 0;
    over[i = 0 until n] { set all = all | a[i]; };
    mut shift: u64 = 16;
    limit[all >> shift != 0] {
        spread[a, spare, shift];
        spread[spare, a, shift + 6];
        set shift += 12;
    };
}

// one round of sort: from `a` to `out`, by the six bits from `shift` on
private func spread[a: slice[u64], out: mut slice[u64], shift: u64] {
    mut first: array[i64, 65];
    over[i = 0 until a.len] { set first[(((a[i] >> shift) & 63) + 1) as i64] += 1; };
    over[k = 1 until 64] { set first[k] += first[k - 1]; };
    over[i = 0 until a.len] {
        expr digit            = ((a[i] >> shift) & 63) as i64;
        set out[first[digit]] = a[i];
        set first[digit] += 1;
    };
}

// The canonical codes for the lengths, most significant bit first: shorter
// codes come first, and symbols of one length are in order.
func codes[code_lengths: slice[u8], out: mut slice[u32]] {
    mut next: array[u32, 33];
    over[s = 0 until code_lengths.len] {
        set next[(code_lengths[s] as i64) + 1] += 1;
    };
    // next[l] is the number of codes of length l - 1; make it the first of l
    mut code: u32 = 0;
    set next[1]   = 0;
    over[l = 1 until 32] {
        expr shorter = next[l];
        set code     = (code +% shorter) << 1;
        set next[l]  = code;
    };
    over[s = 0 until code_lengths.len] {
        expr l = code_lengths[s] as i64;
        if[l != 0] {
            set out[s]  = next[l];
            set next[l] = next[l] +% 1;
        };
    };
}

// the same codes with their bits reversed, for a least-significant-bit-first
// stream
func reversed_codes[code_lengths: slice[u8], out: mut slice[u32]] {
    codes[code_lengths, out];
    over[s = 0 until code_lengths.len] {
        mut v      = out[s];
        mut r: u32 = 0;
        over[k = 0 until code_lengths[s] as i64] {
            set r = (r << 1) | (v & 1);
            set v = v >> 1;
        };
        set out[s] = r;
    };
}
