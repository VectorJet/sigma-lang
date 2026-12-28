/*
 * std/comp/greedy — how std/comp/matcher looks for matches on level 4, and for
 * zstd from level 5 on: in rows, as parse_rows does, but with less to weigh.
 * That lets them search a row and put the position in it in one go.
 */

mode[functional];

use[std::core::integers];
use[HASH, Matcher, TAG_BITS, try_recent from std::comp::matcher];
use[FETCHES_LINES, fetch_line from std::comp::rows];
use[first_place, masks_by_words, tags_from, tags_of_16 from std::comp::rows];
use[UNALIGNED, if_less, match_len, peek32, peek64 from std::comp::wire];
use[raw_at from std::core::memory];

/*
 * Put the positions from `next` up to q in their rows. The tables of these
 * levels are small enough to do without fetching anything early. The addresses
 * and shifts are those of m.
 */
// unsafe: the addresses must be those of src, head and chain, none of them empty
private @unsafe func enter_near[m: Matcher, q: i64, src_at: i64, tags_at: i64, chain_at: i64, shift: u32, drop: u32] {
    expr hash_end = (m.src.len as i64) -% 7;
    expr last     = if_less[q, hash_end];
    if[last -% m.next > 384] {
        m.insert_to[last];
        return;
    };
    mut next    = m.next;
    expr factor = HASH << drop;
    expr sure   = hash_end -% 8;
    limit[next < last] {
        if[FETCHES_LINES && next < sure] {
            expr coming = (((peek64[src_at +% next +% 8] *% factor) >> shift) as[truncate, i64]) >> TAG_BITS;
            fetch_line[tags_at +% (coming << 4)];
            fetch_line[chain_at +% (coming << 6)];
        };
        expr hash  = ((peek64[src_at +% next] *% factor) >> shift) as[truncate, i64];
        expr first = (hash >> TAG_BITS) << 4;
        expr tags  = tags_at +% first;
        mut place  = ((deref[raw_at[tags], u8] as i64) -% 1) & 15;
        if[place == 0] { set place = 15; };
        set deref[raw_at[tags], u8]                                 = (place & 255) as u8;
        set deref[raw_at[tags +% place], u8]                        = (hash & 255) as u8;
        set next                                                    = next +% 1;
        set deref[raw_at[chain_at +% ((first +% place) << 2)], u32] = (next & 0xffffffff) as u32;
    };
    if[q > next] { set next = q; };
    set m.next = next;
}

/*
 * Enter what is before q into the rows, then q itself, and look through the
 * row it goes to: the best match there, the latest first, if it is longer than
 * `least` and gains more than `enough`: its length, and from bit 32 on the
 * distance; 0 for none.
 */
// unsafe: q must have eight bytes, q + least < stop <= src.len, least >= 3, and head and chain must not be empty
private @unsafe func search_near[m: Matcher, q: i64, stop: i64, least: i64, enough: i64] return[i64] {
    expr src_at   = bitcast[addr[m.src[0]], i64];
    expr tags_at  = bitcast[addr[m.head[0]], i64];
    expr chain_at = bitcast[addr[m.chain[0]], i64];
    expr shift    = m.chain_shift;
    expr factor   = HASH << m.drop;
    if[m.next < q] { enter_near[m, q, src_at, tags_at, chain_at, shift, m.drop]; };
    expr here = src_at +% q;
    if[FETCHES_LINES && q +% 16 <= (m.src.len as i64)] {
        expr coming = (((peek64[here +% 8] *% factor) >> shift) as[truncate, i64]) >> TAG_BITS;
        fetch_line[tags_at +% (coming << 4)];
        fetch_line[chain_at +% (coming << 6)];
    };
    expr hash     = ((peek64[here] *% factor) >> shift) as[truncate, i64];
    expr row      = hash >> TAG_BITS;
    expr tags     = tags_at +% (row << 4);
    expr row_at   = chain_at +% (row << 6);
    expr latest   = (deref[raw_at[tags], u8] as i64) & 15;
    mut both: u64 = 0;
    if[UNALIGNED] {
        set both = tags_of_16[tags, hash & 255];
    } else {
        set both = masks_by_words[tags, 8, hash & 255, hash & 255];
    };
    // Turned round so that the latest comes first. Place 0 is no place.
    expr set_ = both & 0xfffe;
    mut hits  = ((set_ | (set_ << 16)) >> (latest as u64)) & 0xffff;
    // q goes in, unless it is there, where the oldest was: that one is kept,
    // and below a distance of 0 stands for it
    mut lost: i64 = 0;
    if[m.next == q] {
        mut place = (latest -% 1) & 15;
        if[place == 0] { set place = 15; };
        expr entry                           = raw_at[row_at +% (place << 2)];
        set lost                             = deref[entry, u32] as i64;
        set deref[entry, u32]                = ((q +% 1) & 0xffffffff) as u32;
        set deref[raw_at[tags], u8]          = (place & 255) as u8;
        set deref[raw_at[tags +% place], u8] = (hash & 255) as u8;
        set m.next                           = q +% 1;
    };
    if[hits == 0] { return 0; };
    expr stop_at  = src_at +% stop;
    expr far      = if_less[m.max_distance, q] as[truncate, u64];
    mut best: i64 = 0;
    mut longest   = least;
    mut gain      = enough;
    mut tries     = m.depth;
    // it must win on the last four bytes before the rest is compared
    mut tail = peek32[here +% least -% 3];
    limit[hits != 0] {
        expr old = (latest +% integers::ctz[hits]) & 15;
        set hits = hits & (hits -% 1);
        mut d    = q +% 1 -% (deref[raw_at[row_at +% (old << 2)], u32] as i64);
        if[((d -% 1) as[truncate, u64]) >= far] {
            if[d != 0] { break; };
            set d = q +% 1 -% lost;
            if[((d -% 1) as[truncate, u64]) >= far] { break; };
        };
        if[peek32[here +% longest -% 3 -% d] == tail] {
            mut p = here;
            limit {
                if[p +% 8 > stop_at] {
                    limit[p < stop_at && deref[raw_at[p], u8] == deref[raw_at[p -% d], u8]] { set p = p +% 1; };
                    break;
                };
                expr diff = peek64[p] ^^ peek64[p -% d];
                if[diff != 0] {
                    set p = p +% (integers::ctz[diff] >> 3);
                    break;
                };
                set p = p +% 8;
            };
            expr n = p -% here;
            if[n > longest] {
                set longest = n;
                expr worth  = n *% 4 -% (63 -% integers::clz[d as[truncate, u64]]);
                // a four-byte match far away costs more than it saves
                if[worth > gain && worth > 0 && (n > 4 || d < 65536)] {
                    set best = n | (d << 32);
                    set gain = worth;
                };
                if[p >= stop_at] { break; };
                set tail = peek32[p -% 3];
            };
        };
        set tries = tries -% 1;
        if[tries == 0] { break; };
    };
    return best;
}

/*
 * From `first_at` on, where no match has been found since `anchor`, go to the
 * first position that may have one, entering what is passed over: see
 * pass_over in std/comp/matcher. What it stops at is not entered.
 */
// unsafe: first_at + 4 <= end <= src.len, head and chain must not be empty, and the latest distance is not 0 and leads into src
private @unsafe func pass_near[m: Matcher, first_at: i64, anchor: i64, end: i64, r0: i64] return[i64] {
    expr src_at   = bitcast[addr[m.src[0]], i64];
    expr tags_at  = bitcast[addr[m.head[0]], i64];
    expr chain_at = bitcast[addr[m.chain[0]], i64];
    expr shift    = m.chain_shift;
    expr factor   = HASH << m.drop;
    expr stop     = if_less[end -% 5, (m.src.len as i64) -% 16];
    mut q         = first_at;
    limit[q < stop] {
        if[m.next != q] {
            if[m.next > q] { break; };
            enter_near[m, q, src_at, tags_at, chain_at, shift, m.drop];
        };
        expr here = src_at +% q;
        if[((peek32[here -% r0] ^^ peek32[here]) & 0xffffff) == 0] { break; };
        if[peek32[here +% 1 -% r0] == peek32[here +% 1]] { break; };
        if[FETCHES_LINES] {
            expr coming = (((peek64[here +% 8] *% factor) >> shift) as[truncate, i64]) >> TAG_BITS;
            fetch_line[tags_at +% (coming << 4)];
            fetch_line[chain_at +% (coming << 6)];
        };
        expr hash     = ((peek64[here] *% factor) >> shift) as[truncate, i64];
        expr row      = hash >> TAG_BITS;
        expr tags     = tags_at +% (row << 4);
        mut both: u64 = 0;
        if[UNALIGNED] {
            set both = tags_of_16[tags, hash & 255];
        } else {
            set both = masks_by_words[tags, 8, hash & 255, hash & 255];
        };
        // place 0 is no place
        if[(both & 0xfffe) != 0] { break; };
        mut place = ((deref[raw_at[tags], u8] as i64) -% 1) & 15;
        if[place == 0] { set place = 15; };
        set deref[raw_at[tags], u8]                                    = (place & 255) as u8;
        set deref[raw_at[tags +% place], u8]                           = (hash & 255) as u8;
        set deref[raw_at[chain_at +% (row << 6) +% (place << 2)], u32] = ((q +% 1) & 0xffffffff) as u32;
        set m.next                                                     = q +% 1;
        set q                                                          = q +% 1 +% ((q -% anchor) >> 8);
    };
    return q;
}

/*
 * parse for level 4, and for 5 without values: it takes the first match it
 * finds.
 *
 * What the raw loads and stores rest on: `at` + 4 <= end <= src.len, and a
 * position is hashed only when it has eight bytes; the hash of one leads to a
 * row inside head and chain, and a place is below 16; from `settled` on every
 * recent distance leads into src; and each match takes three triples, for
 * which there is room as long as count + 3 <= cap.
 */
internal func parse_near[m: Matcher, start: i64, end: i64] return[i64] {
    expr size = m.src.len as i64;
    if[start < 0 || end > size || end - start < 4 || m.head.len == 0 || m.chain.len == 0 || m.next < 0 || m.triples.len < 3] {
        m.insert_to[end];
        return 0;
    };
    expr cap       = m.triples.len as i64;
    expr eager     = m.eager;
    expr nice      = m.nice;
    expr max_len   = m.max_len;
    expr hash_end  = size - 7;       // from here on there are no eight bytes
    mut settled    = m.recent_max[]; // from here on all recent distances lead into src
    mut r0         = m.recent[0];
    mut count: i64 = 0;
    mut anchor     = start;
    mut at         = start;
    @unsafe {
        expr src_at  = bitcast[addr[m.src[0]], i64];
        expr triples = bitcast[addr[m.triples[0]], i64];
        limit {
            expr here         = src_at +% at;
            mut from_at       = at;
            mut len: i64      = 0;
            mut distance: i64 = 0;
            // A match at the next byte by the latest distance costs next to
            // nothing, and if it is `eager` bytes long it will do.
            if[at +% 5 <= end && r0 > 0 && r0 <= at && peek32[here +% 1 -% r0] == peek32[here +% 1]] {
                expr n = match_len[m.src, at +% 1 -% r0, at +% 1, if_less[end, at +% 1 +% max_len]];
                if[n >= eager] {
                    set from_at  = at +% 1;
                    set len      = n;
                    set distance = r0;
                };
            };
            if[len == 0] {
                // the best match here: first by the latest distances
                expr stop     = if_less[end, at +% max_len];
                mut gain: i64 = 0;
                mut again     = true;
                if[at >= settled] {
                    // Only the latest here: the other two, which the levels above
                    // look at as well, save 0.5% and take a twentieth longer.
                    set again = ((peek32[here -% r0] ^^ peek32[here]) & 0xffffff) == 0;
                };
                if[again] {
                    expr found   = try_recent[m, at, stop];
                    set len      = found & 0xffffffff;
                    set distance = (found >> 32) & 0xfffffff;
                    set gain     = len *% 4 -% (found >> 60) *% 2;
                };
                // then those in its row
                if[at < hash_end] {
                    mut longest = len;
                    if[longest < 3] { set longest = 3; };
                    if[longest < nice && at +% longest < stop] {
                        expr found = search_near[m, at, stop, longest, gain];
                        if[found != 0] {
                            set len      = found & 0xffffffff;
                            set distance = found >> 32;
                        };
                    };
                };
                if[len == 0] {
                    // look less often where nothing has matched for long
                    set at = at +% 1 +% ((at -% anchor) >> 8);
                    if[at +% 4 > end] { break; };
                    if[at >= settled && r0 > 0] {
                        set at = pass_near[m, at, anchor, end, r0];
                        if[at +% 4 > end] { break; };
                    };
                    continue;
                };
                // it may have begun earlier
                limit[from_at > anchor && from_at > distance && len < max_len &&
                    deref[raw_at[src_at +% from_at -% 1], u8] == deref[raw_at[src_at +% from_at -% 1 -% distance], u8]] {
                    set from_at = from_at -% 1;
                    set len     = len +% 1;
                };
            };
            expr out                         = triples +% (count << 2);
            set deref[raw_at[out], u32]      = ((from_at -% anchor) & 0xffffffff) as u32;
            set deref[raw_at[out +% 4], u32] = (len & 0xffffffff) as u32;
            set deref[raw_at[out +% 8], u32] = (distance & 0xffffffff) as u32;
            set count += 3;
            if[distance != r0] {
                m.use_distance[distance];
                set settled = m.recent_max[];
                set r0      = m.recent[0];
            };
            set at     = from_at +% len;
            set anchor = at;
            if[count + 3 > cap || at +% 4 > end] { break; };
        };
    };
    // the last stride may have led past the end
    m.insert_to[if_less[at, end]];
    if[count + 3 <= cap] { m.insert_to[end]; };
    return count / 3;
}

// how far src goes on at p as it does d before, up to stop_at
// unsafe: p - d and stop_at must be addresses in src, and d > 0
private @unsafe func goes_on[p: i64, d: i64, stop_at: i64] return[i64] {
    mut q = p;
    limit[q +% 8 <= stop_at] {
        expr diff = peek64[q] ^^ peek64[q -% d];
        if[diff != 0] { return q +% (integers::ctz[diff] >> 3); };
        set q = q +% 8;
    };
    limit[q < stop_at && deref[raw_at[q], u8] == deref[raw_at[q -% d], u8]] { set q = q +% 1; };
    return q;
}

/*
 * What search_near does, for parse_greedy: the match of four bytes or more that
 * gains most. The addresses are those of m.
 */
// unsafe: q must have sixteen bytes, q + 4 < stop <= src.len, and the addresses must be those of src, head and chain, none of them empty
private @unsafe func search_first[T][
    m: Matcher,
    q: i64,
    src_at: i64,
    tags_at: i64,
    chain_at: i64,
    stop_at: i64,
    least: i64,
    enough: i64,
] return[i64] {
    expr shift = m.chain_shift;
    if[m.next < q] { enter_near[m, q, src_at, tags_at, chain_at, shift, m.drop]; };
    expr factor = HASH << m.drop;
    expr here   = src_at +% q;
    if[FETCHES_LINES] {
        expr coming = (((peek64[here +% 8] *% factor) >> shift) as[truncate, i64]) >> TAG_BITS;
        fetch_line[tags_at +% (coming << 4)];
        fetch_line[chain_at +% (coming << 6)];
    };
    expr hash   = ((peek64[here] *% factor) >> shift) as[truncate, i64];
    expr row    = hash >> TAG_BITS;
    expr tags   = tags_at +% (row << 4);
    expr row_at = chain_at +% (row << 6);
    expr latest = (deref[raw_at[tags], u8] as i64) & 15;
    mut hits    = tags_from[tags, hash & 255, latest];
    // q goes in, unless it is there, where the oldest was: that one is kept,
    // and below a distance of 0 stands for it
    mut lost: i64 = 0;
    if[m.next == q] {
        mut place = (latest -% 1) & 15;
        if[place == 0] { set place = 15; };
        expr entry                           = raw_at[row_at +% (place << 2)];
        set lost                             = deref[entry, u32] as i64;
        set deref[entry, u32]                = ((q +% 1) & 0xffffffff) as u32;
        set deref[raw_at[tags], u8]          = (place & 255) as u8;
        set deref[raw_at[tags +% place], u8] = (hash & 255) as u8;
        set m.next                           = q +% 1;
    };
    mut best: i64 = 0;
    mut longest   = least;
    mut gain      = enough;
    if[hits == 0] { return 0; };
    expr far  = if_less[m.max_distance, q] as[truncate, u64];
    mut tries = m.depth;
    if[T == u16] { set tries = m.second; };
    // it must win on the last four bytes before the rest is compared
    mut tail = peek32[here +% least -% 3];
    limit[hits != 0] {
        expr old = (latest +% first_place[hits]) & 15;
        set hits = hits & (hits -% 1);
        mut d    = q +% 1 -% (deref[raw_at[row_at +% (old << 2)], u32] as i64);
        if[((d -% 1) as[truncate, u64]) >= far] {
            if[d != 0] { break; };
            set d = q +% 1 -% lost;
            if[((d -% 1) as[truncate, u64]) >= far] { break; };
        };
        if[peek32[here +% longest -% 3 -% d] == tail] {
            expr p = goes_on[here, d, stop_at];
            expr n = p -% here;
            if[n > longest] {
                set longest = n;
                expr worth  = n *% 4 -% (63 -% integers::clz[d as[truncate, u64]]);
                if[worth > gain] {
                    set best = n | (d << 32);
                    set gain = worth;
                };
                if[p >= stop_at] { break; };
                set tail = peek32[p -% 3];
            };
        };
        set tries = tries -% 1;
        if[tries == 0] { break; };
    };
    return best;
}

/*
 * parse for zstd's levels 5 to 9. With T u8 it takes the first match there is,
 * one by the latest distance, here or at the next byte, without a search; else
 * it looks for a better one at the next byte as long as there are any, and
 * with u32 at the one after that too. Right after a match the distance before
 * it is tried. The triples are as in
 * parse_fast[u32], with the values that stand for the distances.
 */
internal func parse_greedy[T][m: Matcher, start: i64, end: i64] return[i64] {
    expr size = m.src.len as i64;
    if[start < 0 || end > size || end - start < 4 || m.head.len == 0 || m.chain.len == 0 || m.next < 0 || m.triples.len < 3 ||
        m.recent[0] < 1] {
        m.insert_to[end];
        return 0;
    };
    expr cap       = m.triples.len as i64;
    expr last      = if_less[end - 5, size - 16];
    mut r0         = m.recent[0];
    mut r1         = m.recent[1];
    mut r2         = m.recent[2];
    mut count: i64 = 0;
    mut anchor     = start;
    mut at         = start;
    if[at < r0] { set at = r0; }; // from here on r0 leads into src
    @unsafe {
        expr src_at   = bitcast[addr[m.src[0]], i64];
        expr tags_at  = bitcast[addr[m.head[0]], i64];
        expr chain_at = bitcast[addr[m.chain[0]], i64];
        expr triples  = bitcast[addr[m.triples[0]], i64];
        expr stop_at  = src_at +% end;
        expr content  = m.content;
        limit[at <= last && count +% 3 <= cap] {
            expr here    = src_at +% at;
            mut from_at  = at +% 1;
            mut after    = 0;
            mut distance = r0;
            mut value    = 1;
            if[((peek32[here -% r0] ^^ peek32[here]) & 0xffffff) == 0 && at > anchor] {
                set from_at = at;
                set after   = goes_on[here +% 3, r0, stop_at] -% src_at;
            } elif[peek32[here +% 1 -% r0] == peek32[here +% 1]] {
                set after = goes_on[here +% 5, r0, stop_at] -% src_at;
            };
            if[T != u8 || after == 0] {
                mut least: i64 = 3;
                mut gain: i64  = 0; // four for each byte, less the bits of the distance
                if[T != u8 && after != 0] {
                    if[after -% from_at > 3] { set least = after -% from_at; };
                    set gain = (after -% from_at) *% 4;
                };
                if[T == u8 || at +% least < end] {
                    expr found = search_first[u8][m, at, src_at, tags_at, chain_at, stop_at, least, gain];
                    if[found != 0] {
                        set distance = found >> 32;
                        set from_at  = at;
                        set after    = at +% (found & 0xffffffff);
                        if[T != u8] { set gain = (after -% at) *% 4 -% (63 -% integers::clz[distance as[
                            truncate,
                            u64,
                        ]]); };
                    };
                };
                if[after == 0] {
                    // look less often where nothing has matched for long
                    set at = at +% 1 +% ((at -% anchor) >> 8);
                    if[at <= last] { set at = pass_near[m, at, anchor, end, r0]; };
                    continue;
                };
                if[T != u8] {
                    // a better one may begin at the next byte
                    mut missed = false;
                    limit[at < last && after -% from_at < content] {
                        set at     = at +% 1;
                        expr next_ = src_at +% at;
                        mut better = false;
                        if[peek32[next_ -% r0] == peek32[next_]] {
                            expr till = goes_on[next_ +% 4, r0, stop_at] -% src_at;
                            if[(till -% at) *% 4 > gain +% 1] {
                                set better   = true;
                                set gain     = (till -% at) *% 4;
                                set from_at  = at;
                                set after    = till;
                                set distance = r0;
                            };
                        };
                        mut bar = gain;
                        if[!better] { set bar = gain +% 4; };
                        if[T == u32 && missed && !better] { set bar = gain +% 7; };
                        mut some = bar >> 2;
                        if[some < 3] { set some = 3; };
                        if[at +% some < end] {
                            expr found = search_first[u16][m, at, src_at, tags_at, chain_at, stop_at, some, bar];
                            if[found != 0] {
                                set better   = true;
                                set distance = found >> 32;
                                set from_at  = at;
                                set after    = at +% (found & 0xffffffff);
                                set gain     = (after -% at) *% 4 -% (63 -% integers::clz[distance as[truncate, u64]]);
                            };
                        };
                        if[!better] {
                            if[T == u16 || missed] { break; };
                            set missed = true;
                            continue;
                        };
                        set missed = false;
                    };
                };
                // it may have begun earlier
                limit[from_at > anchor && from_at > distance &&
                    deref[raw_at[src_at +% from_at -% 1], u8] == deref[raw_at[src_at +% from_at -% 1 -% distance], u8]] {
                    set from_at = from_at -% 1;
                };
                expr off = (from_at == anchor) as i64;
                if[distance != r0 || off == 1] {
                    if[distance == r1 && distance != r0] {
                        set value = 2 -% off;
                    } else {
                        set value = distance +% 3;
                        set r2    = r1;
                    };
                    set r1 = r0;
                    set r0 = distance;
                };
            };
            expr out                         = triples +% (count << 2);
            set deref[raw_at[out], u32]      = ((from_at -% anchor) & 0xffffffff) as u32;
            set deref[raw_at[out +% 4], u32] = ((after -% from_at) & 0xffffffff) as u32;
            set deref[raw_at[out +% 8], u32] = (value & 0xffffffff) as u32;
            set count                        = count +% 3;
            set at                           = after;
            set anchor                       = after;
            // the distance before this one often works right away, and as no
            // literals are between, it is always the first value
            limit[at <= last && count +% 3 <= cap && ((r1 -% 1) as[truncate, u64]) < (at as[truncate, u64]) &&
                peek32[src_at +% at] == peek32[src_at +% at -% r1]] {
                expr d                             = r1;
                set r1                             = r0;
                set r0                             = d;
                expr till                          = goes_on[src_at +% at +% 4, d, stop_at] -% src_at;
                expr next_                         = triples +% (count << 2);
                set deref[raw_at[next_], u32]      = 0;
                set deref[raw_at[next_ +% 4], u32] = ((till -% at) & 0xffffffff) as u32;
                set deref[raw_at[next_ +% 8], u32] = 1;
                set count                          = count +% 3;
                set at                             = till;
                set anchor                         = till;
            };
        };
    };
    set m.recent[0] = r0;
    set m.recent[1] = r1;
    set m.recent[2] = r2;
    // the last stride may have led past the end
    m.insert_to[if_less[at, end]];
    if[count + 3 <= cap] { m.insert_to[end]; };
    return count / 3;
}
