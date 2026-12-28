/*
 * std/comp/bzip2/sort — all rotations of a block in order, which is what the
 * Burrows-Wheeler transform needs.
 *
 * Read around the ring, a place is a valley when the rotation there comes
 * before the one a place earlier and before the one a place later. At most
 * every other place is one, a third in most data, and only their rotations
 * are compared. The order of all others follows from theirs in two passes
 * over the block (induced sorting, as in Itoh and Tanaka, and in Nong, Zhang
 * and Chan).
 *
 * The valleys are sorted by their text, four bytes at a time, until they are
 * told apart or DEEP bytes are the same. Those left are then sorted by the
 * places of the valleys that come after them, first the next one, then the
 * 2nd, 4th, 8th (Larsson and Sadakane), so that no input is a slow one.
 */

mode[functional];

use[std::comp::bzip2];
use[raw_at from std::core::memory];
use[peek32 from std::comp::wire];

const PAIRS: i64 = 65537;

// entries of room that sort_rotations wants beside two for each byte
const ROOM_SPARE: i64 = 8;

/*
 * What sort_rotations leaves: for each rotation in order, where it starts,
 * and from bit LAST_SHIFT up the byte before that, which is the last of the
 * rotation. The two bits above are for the passes that made it.
 */
const LAST_SHIFT: u32    = 20;
private const PLACE: u32 = 0xfffff;
private const FALLS: u32 = 0x10000000;         // the place before has a later rotation
private const RISES: u32 = 0x20000000;         // the place before has an earlier one
private const DEEP: i64  = 22;
private const FEW: i64   = 192;                // 24 words of 8 bytes
private const LOW: u64   = 0xffffffff;
private const DONE: u64  = 0x8000000000000000; // with a count: so many are placed

/*
 * Everything is an address. Entries of `list` are 8 bytes, a key above and
 * below it where the rotation starts, or, in by_followers, the number of the
 * valley. Those of `valleys` and `number` are 4.
 */
private store Ring {
    text:         i64;
    n:            i64;
    list:         i64;
    valleys:      i64;  // where each is, ascending
    number:       i64;  // half of where a valley is -> which it is
    mut count:    i64;  // of valleys
    mut seed:     u32;
    mut unsorted: bool; // some were the same for DEEP bytes
}

// unsafe: text must be the address of n bytes, and 0 <= at < 2 * n
private @unsafe func four_bytes[text: i64, n: i64, at: i64] return[u64] {
    if[at +% 4 <= n] {
        // turned round, so that the first byte counts most
        expr w = peek32[text +% at] as u64;
        expr v = ((w & 0xff00ff) << 8) | ((w >> 8) & 0xff00ff);
        return ((v & 0xffff) << 16) | (v >> 16);
    };
    mut v: u64 = 0;
    over[k = 0 until 4] { set v = (v << 8) | (deref[raw_at[text +% (at +% k) % n], u8] as u64); };
    return v;
}

/*
 * Sort the words from address `from_at` until `end`, all of them different.
 * unsafe: both must be addresses in, or at the end of, one run of words.
 */
private @unsafe func sort_words[from_at: i64, end: i64, seed: u32] {
    mut lo   = from_at;
    mut hi   = end;
    mut luck = seed;
    // in order already, as repeats often are?
    mut p = lo +% 8;
    limit[p < hi && deref[raw_at[p -% 8], u64] < deref[raw_at[p], u64]] { set p = p +% 8; };
    if[p >= hi] { return; };
    limit[hi -% lo > FEW] {
        // the middle one of three, two of them picked so that nobody can
        // foresee them; it is not the largest, which ends the scans below
        set luck  = luck *% 1664525 +% 1013904223;
        expr half = (hi -% lo) >> 4;
        expr one  = (((luck >> 16) as i64) *% half) >> 16;
        expr two  = half +% ((((luck & 0xffff) as i64) *% (half >> 1)) >> 16);
        mut a     = deref[raw_at[lo +% (one << 3)], u64];
        mut b     = deref[raw_at[lo +% (two << 3)], u64];
        expr c    = deref[raw_at[hi -% 8], u64];
        if[a > b] {
            expr t = a;
            set a  = b;
            set b  = t;
        };
        if[c < b] {
            set b = c;
            if[a > b] { set b = a; };
        };
        mut i = lo;
        mut j = hi -% 8;
        limit {
            mut x = deref[raw_at[i], u64];
            limit[x < b] {
                set i = i +% 8;
                set x = deref[raw_at[i], u64];
            };
            mut y = deref[raw_at[j], u64];
            limit[y > b] {
                set j = j -% 8;
                set y = deref[raw_at[j], u64];
            };
            if[i >= j] { break; };
            set deref[raw_at[i], u64] = y;
            set deref[raw_at[j], u64] = x;
            set i                     = i +% 8;
            set j                     = j -% 8;
        };
        expr cut = j +% 8;
        // the smaller part by a call, so that calls do not pile up
        if[cut -% lo < hi -% cut] {
            sort_words[lo, cut, luck];
            set lo = cut;
        } else {
            sort_words[cut, hi, luck];
            set hi = cut;
        };
    };
    set p = lo +% 8;
    limit[p < hi] {
        expr v = deref[raw_at[p], u64];
        mut q  = p;
        limit[q > lo] {
            expr w = deref[raw_at[q -% 8], u64];
            if[w < v] { break; };
            set deref[raw_at[q], u64] = w;
            set q                     = q -% 8;
        };
        set deref[raw_at[q], u64] = v;
        set p                     = p +% 8;
    };
}

// How far it is from the valley at `at` to the next.
// unsafe: the ring must be a whole one, with a valley there
private @unsafe func to_next[r: Ring, at: i64] return[i64] {
    expr next = (deref[raw_at[r.number +% ((at >> 1) << 2)], u32] as i64) +% 1;
    if[next == r.count] { return (deref[raw_at[r.valleys], u32] as i64) +% r.n -% at; };
    return (deref[raw_at[r.valleys +% (next << 2)], u32] as i64) -% at;
}

// Whether text has done its part for a group that is the same for `depth`
// bytes: it has when they reach the next valley, as far on for all of them.
// unsafe: as for by_text
private @unsafe func deep_enough[r: Ring, first: i64, end: i64, depth: i64] return[bool] {
    if[depth < DEEP] { return false; };
    expr far = to_next[r, (deref[raw_at[first], u64] & LOW) as[truncate, i64]];
    if[far > depth] { return false; };
    mut p = first +% 8;
    limit[p < end] {
        if[to_next[r, (deref[raw_at[p], u64] & LOW) as[truncate, i64]] != far] { return false; };
        set p = p +% 8;
    };
    return true;
}

/*
 * Sort the group in list[from_at until to_at], the same for `width` bytes and
 * with the four after those for keys. Above each entry it leaves the last
 * place of the group the entry ends in.
 * unsafe: both must be addresses in, or at the end of, the list of a whole ring
 */
private @unsafe func by_text[r: Ring, from_at: i64, to_at: i64, width: i64] {
    mut first = from_at;
    mut end   = to_at;
    mut depth = width;
    limit {
        sort_words[first, end, r.seed];
        set r.seed = r.seed +% 0x9e3779b9;
        set depth  = depth +% 4;
        // the largest group is for the next turn, the others for calls
        mut big: i64     = 0;
        mut big_end: i64 = 0;
        mut at           = first;
        limit[at < end] {
            expr e   = deref[raw_at[at], u64];
            expr key = e >> 32;
            mut stop = at +% 8;
            limit[stop < end && deref[raw_at[stop], u64] >> 32 == key] { set stop = stop +% 8; };
            expr last = (((stop -% r.list) >> 3) -% 1) as[truncate, u64];
            if[stop -% at == 8] {
                set deref[raw_at[at], u64] = (last << 32) | (e & LOW);
            } elif[deep_enough[r, at, stop, depth]] {
                set r.unsorted = true;
                mut p          = at;
                limit[p < stop] {
                    set deref[raw_at[p], u64] = (last << 32) | (deref[raw_at[p], u64] & LOW);
                    set p                     = p +% 8;
                };
            } else {
                mut p = at;
                limit[p < stop] {
                    expr place = deref[raw_at[p], u64] & LOW;
                    mut from_  = (place as[truncate, i64]) +% depth;
                    if[from_ >= r.n] { set from_ = from_ % r.n; };
                    set deref[raw_at[p], u64] = (four_bytes[r.text, r.n, from_] << 32) | place;
                    set p                     = p +% 8;
                };
                if[stop -% at > big_end -% big] {
                    if[big != 0] { by_text[r, big, big_end, depth]; };
                    set big     = at;
                    set big_end = stop;
                } else {
                    by_text[r, at, stop, depth];
                };
            };
            set at = stop;
        };
        if[big == 0] { return; };
        set first = big;
        set end   = big_end;
    };
}

/*
 * Sort what by_text left the same. `number` becomes the rank of each valley:
 * the last place of its group.
 * unsafe: the ring must be a whole one that by_text is done with
 */
private @unsafe func by_followers[r: Ring] {
    expr m    = r.count;
    expr list = r.list;
    expr rank = r.number;
    expr stop = list +% (m << 3);
    // from places to numbers, before the ranks take the room of those
    mut p = list;
    limit[p < stop] {
        expr e                    = deref[raw_at[p], u64];
        expr i                    = deref[raw_at[rank +% (((e & LOW) >> 1 << 2) as[truncate, i64])], u32] as u64;
        set deref[raw_at[p], u64] = (e & ~LOW) | i;
        set p                     = p +% 8;
    };
    set p = list;
    limit[p < stop] {
        expr e                                                               = deref[raw_at[p], u64];
        set deref[raw_at[rank +% (((e & LOW) << 2) as[truncate, i64])], u32] = (e >> 32) as u32;
        if[(e >> 32) as i64 == (p -% list) >> 3 && (p == list || deref[raw_at[p -% 8], u64] >> 32 != e >> 32)] {
            // alone; the comparison above may see a mark, which no key equals
            set deref[raw_at[p], u64] = DONE | 1;
        };
        set p = p +% 8;
    };

    mut h: i64 = 1;
    limit[h < m && deref[raw_at[list], u64] != (DONE | (m as[truncate, u64]))] {
        mut at        = list;
        mut done: i64 = 0; // bytes before `at` that hold placed ones, in a row
        limit[at < stop] {
            expr e = deref[raw_at[at], u64];
            if[(e & DONE) != 0] {
                expr run = ((e & ~DONE) << 3) as[truncate, i64];
                set done = done +% run;
                set at   = at +% run;
                continue;
            };
            if[done > 0] { set deref[raw_at[at -% done], u64] = DONE | ((done >> 3) as u64); };
            set done = 0;
            expr end = list +% (((deref[raw_at[rank +% (((e & LOW) << 2) as[truncate, i64])], u32] as i64) +% 1) << 3);
            set p    = at;
            limit[p < end] {
                expr i    = deref[raw_at[p], u64] & LOW;
                mut after = (i as[truncate, i64]) +% h;
                if[after >= m] { set after = after -% m; };
                set deref[raw_at[p], u64] = ((deref[raw_at[rank +% (after << 2)], u32] as u64) << 32) | i;
                set p                     = p +% 8;
            };
            sort_words[at, end, r.seed];
            set r.seed = r.seed +% 0x9e3779b9;
            limit[at < end] {
                expr key = deref[raw_at[at], u64] >> 32;
                expr was = at;
                set at   = at +% 8;
                limit[at < end && deref[raw_at[at], u64] >> 32 == key] { set at = at +% 8; };
                expr last = (((at -% list) >> 3) -% 1) as[truncate, u32];
                set p     = was;
                limit[p < at] {
                    set deref[raw_at[rank +% (((deref[raw_at[p], u64] & LOW) << 2) as[truncate, i64])], u32] = last;
                    set p                                                                                    = p +% 8;
                };
                if[at -% was == 8] { set deref[raw_at[was], u64] = DONE | 1; };
            };
        };
        if[done > 0] { set deref[raw_at[at -% done], u64] = DONE | ((done >> 3) as u64); };
        set h = h << 1;
    };

    // groups still left are rotations with nothing to tell them apart
    mut at = list;
    limit[at < stop] {
        expr e = deref[raw_at[at], u64];
        if[(e & DONE) != 0] {
            set at = at +% (((e & ~DONE) << 3) as[truncate, i64]);
        } else {
            expr end = list +% (((deref[raw_at[rank +% (((e & LOW) << 2) as[truncate, i64])], u32] as i64) +% 1) << 3);
            limit[at < end] {
                expr i                                                       = deref[raw_at[at], u64] & LOW;
                set deref[raw_at[rank +% ((i << 2) as[truncate, i64])], u32] = ((at -% list) >> 3) as[truncate, u32];
                set at                                                       = at +% 8;
            };
        };
    };
    over[i = 0 until m] {
        expr place                                                                           = deref[raw_at[r.valleys +% (i << 2)], u32] as u64;
        set deref[raw_at[list +% ((deref[raw_at[rank +% (i << 2)], u32] as i64) << 3)], u64] = place;
    };
}

/*
 * The rotations of data in order, into room[0 until data.len], as told at
 * LAST_SHIFT. Returns which of them is data itself. Rotations that are the
 * same come in any order.
 *
 * data has at most 2^20 - 1 bytes, and room 2 * data.len + ROOM_SPARE entries.
 * `pairs` is scratch of PAIRS entries, or none.
 *
 * What the raw loads and stores rest on: with m valleys, 2 * m <= n, the list
 * is at the start of room (moved up by one entry if that makes it aligned),
 * then come the numbers, n / 2 + 1 entries, and the valleys are the last m;
 * together that is no more than 2 * n + 2. Later, room has the rotations in
 * its first n entries, and the sorted valleys from entry n + 4 on, which is
 * past the end of the list they are taken from. An index into any of these is
 * a place in data, a number below m, or one that counts entries of the kind.
 * Each byte value has as many entries as it has places, the ones whose next
 * byte is lower or the same before the others, and each place is put once.
 */
internal func sort_rotations[data: slice[u8], room: mut slice[u32], pairs: mut slice[u32]] return[i64] {
    expr n = data.len as i64;
    if[n == 0] { return 0; };
    expr need  = n * 2 + ROOM_SPARE;
    expr _last = room[need - 1];
    mut few: array[u32, 257];
    mut width: i64 = 1;
    mut kinds      = few[..];
    if[(pairs.len as i64) >= PAIRS] {
        set width = 2;
        set kinds = pairs[0 until PAIRS];
    };
    over[k = 0 until kinds.len] { set kinds[k] = 0; };
    expr back      = data[n - 1];
    mut other: i64 = 0;
    limit[other < n && data[other] == back] { set other += 1; };
    if[n > (PLACE as i64)] { halt; }; // no level has blocks like that
    if[other == n] {
        // one byte over and over
        over[k = 0 until n] { set room[k] = (k as u32) | ((back as u32) << LAST_SHIFT); };
        return 0;
    };

    mut heads: array[i64, 256]; // counts to begin with, then addresses
    mut tails: array[i64, 256];
    mut seeds: array[i64, 256]; // how many valleys each byte has
    mut origin: i64 = 0;
    @unsafe {
        expr text  = bitcast[addr[data[0]], i64];
        expr base  = bitcast[addr[room[0]], i64];
        expr table = bitcast[addr[kinds[0]], i64];
        expr head  = bitcast[addr[heads[0]], i64];
        expr tail  = bitcast[addr[tails[0]], i64];
        expr top   = base +% (need << 2);

        // From the back: does the rotation at i come before the next one, and
        // if so, does the one at i - 1 not? Those are the valleys.
        mut low       = (data[other] > back) as i64;
        expr low_back = low;
        mut b         = back as i64;
        mut valleys   = top;
        mut i         = n -% 1;
        set heads[b]  = 1;
        limit[i > 0] {
            expr a               = deref[raw_at[text +% i -% 1], u8] as i64;
            expr slot            = raw_at[head +% (a << 3)];
            set deref[slot, i64] = deref[slot, i64] +% 1;
            // a < b, or the same and low
            expr next                            = ((a -% b -% low) >> 63) & 1;
            set deref[raw_at[valleys -% 4], u32] = i as u32;
            set valleys                          = valleys -% ((low & (next ^^ 1)) << 2);
            set low                              = next;
            set b                                = a;
            set i                                = i -% 1;
        };
        if[low == 1 && low_back == 0] {
            set valleys                     = valleys -% 4;
            set deref[raw_at[valleys], u32] = 0;
        };
        expr m      = (top -% valleys) >> 2;
        expr list   = (base +% 7) & ~7;
        expr number = list +% (m << 3);

        // into groups by the first byte or two
        mut k: i64 = 0;
        limit[k < m] {
            expr at                                            = deref[raw_at[valleys +% (k << 2)], u32] as i64;
            set deref[raw_at[number +% ((at >> 1) << 2)], u32] = k as u32;
            expr v                                             = deref[raw_at[text +% at], u8] as i64;
            set seeds[v]                                       = seeds[v] +% 1;
            mut kind                                           = v;
            if[width == 2] { set kind = (four_bytes[text, n, at] >> 16) as i64; };
            expr slot            = raw_at[table +% (kind << 2)];
            set deref[slot, u32] = deref[slot, u32] +% 1;
            set k                = k +% 1;
        };
        mut sum: u32 = 0;
        over[v = 0 until kinds.len] {
            expr c       = kinds[v];
            set kinds[v] = sum;
            set sum      = sum +% c;
        };
        set k = 0;
        limit[k < m] {
            expr at  = deref[raw_at[valleys +% (k << 2)], u32] as i64;
            mut kind = (four_bytes[text, n, at] >> 16) as i64;
            if[width == 1] { set kind = kind >> 8; };
            expr slot            = raw_at[table +% (kind << 2)];
            expr place           = deref[slot, u32];
            set deref[slot, u32] = place +% 1;
            set deref[
                raw_at[list +% ((place as i64) << 3)],
                u64,
            ] = (four_bytes[text, n, (at +% width) % n] << 32) | (at as[truncate, u64]);
            set k = k +% 1;
        };
        mut ring = Ring[
            text = text,
            n = n,
            list = list,
            valleys = valleys,
            number = number,
            count = m,
            seed = 2463534242,
            unsorted = false,
        ];
        mut start: i64 = 0;
        over[v = 0 until kinds.len - 1] {
            expr end = kinds[v] as i64;
            if[end -% start == 1] {
                expr slot            = raw_at[list +% (start << 3)];
                set deref[slot, u64] = ((start as u64) << 32) | (deref[slot, u64] & LOW);
            } elif[end > start] {
                by_text[ring, list +% (start << 3), list +% (end << 3), width];
            };
            set start = end;
        };
        if[ring.unsorted] { by_followers[ring]; };

        // the valleys go to the end of the entries of their byte
        expr sorted = base +% ((n +% 4) << 2);
        set k       = 0;
        limit[k < m] {
            set deref[raw_at[sorted +% (k << 2)], u32] = (deref[raw_at[list +% (k << 3)], u64] & LOW) as u32;
            set k                                      = k +% 1;
        };
        over[j = 0 until n] { set room[j] = 0; };
        mut from_ = sorted;
        mut to_at = base;
        over[c = 0 until 256] {
            expr end     = to_at +% (heads[c] << 2);
            set heads[c] = to_at;
            set tails[c] = end;
            set to_at    = end -% (seeds[c] << 2);
            limit[to_at < end] {
                expr at    = deref[raw_at[from_], u32] as i64;
                mut before = at -% 1;
                if[before < 0] { set before = n -% 1; };
                set deref[
                    raw_at[to_at],
                    u32,
                ] = (at as u32) | ((deref[raw_at[text +% before], u8] as u32) << LAST_SHIFT) | FALLS;
                set from_ = from_ +% 4;
                set to_at = to_at +% 4;
            };
        };

        // Upwards: a rotation whose next one is lower comes in the order of
        // those next ones, which have been passed by then.
        expr last_entry = base +% ((n -% 1) << 2);
        mut p           = base;
        limit[p <= last_entry] {
            expr e = deref[raw_at[p], u32];
            if[(e & FALLS) != 0] {
                expr c               = ((e >> LAST_SHIFT) & 255) as i64;
                expr slot            = raw_at[head +% (c << 3)];
                expr place           = deref[slot, i64];
                set deref[slot, i64] = place +% 4;
                mut at               = ((e & PLACE) as i64) -% 1;
                if[at < 0] { set at = n -% 1; };
                mut before = at -% 1;
                if[before < 0] {
                    set before = n -% 1;
                    set origin = (place -% base) >> 2;
                };
                expr d   = deref[raw_at[text +% before], u8] as i64;
                mut kind = FALLS;
                if[d < c] { set kind = RISES; };
                set deref[raw_at[place], u32] = (at as[truncate, u32]) | ((d as[truncate, u32]) << LAST_SHIFT) | kind;
            };
            set p = p +% 4;
        };
        // Downwards, the same for those whose next one is higher. They take
        // the entries of the valleys, which are among them.
        set p = last_entry;
        limit[p >= base] {
            expr e = deref[raw_at[p], u32];
            if[(e & RISES) != 0] {
                expr c               = ((e >> LAST_SHIFT) & 255) as i64;
                expr slot            = raw_at[tail +% (c << 3)];
                expr place           = deref[slot, i64] -% 4;
                set deref[slot, i64] = place;
                mut at               = ((e & PLACE) as i64) -% 1;
                if[at < 0] { set at = n -% 1; };
                mut before = at -% 1;
                if[before < 0] {
                    set before = n -% 1;
                    set origin = (place -% base) >> 2;
                };
                expr d        = deref[raw_at[text +% before], u8] as i64;
                mut kind: u32 = 0;
                if[d <= c] { set kind = RISES; };
                set deref[raw_at[place], u32] = (at as[truncate, u32]) | ((d as[truncate, u32]) << LAST_SHIFT) | kind;
            };
            set p = p -% 4;
        };
    };
    return origin;
}
