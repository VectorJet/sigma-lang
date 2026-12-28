/*
 * std/comp/fast — how std/comp/matcher looks for matches on its first three
 * levels: with one candidate for a position, or two. See there for the tables.
 */

mode[functional];

use[std::core::integers];
use[HASH, Matcher from std::comp::matcher];
use[if_less, peek32, peek64 from std::comp::wire];
use[raw_at from std::core::memory];

// the fast levels look a byte less often for every 2^STRIDE without a match
private const STRIDE: u32 = 7;

// An entry of the tables: some more of the product in the lowest byte, and
// the position + 1 above it. The difference of two then has zeros there if
// they are alike in that, and the distance above them.
private isolated func entry_of[
    next: i64,
    hash: u64,
] return[u64] { return ((hash >> 40) & 255) | ((next << 8) as[truncate, u64]); }

/*
 * parse for the fast levels: one candidate a position, the latest one, and
 * strides that grow where nothing matches.
 *
 * What the raw loads and stores rest on: `at` + 9 < end <= src.len for the
 * words of a position and the one after it, and a match begins 12 bytes or
 * more before the end of src, which is what is compared of it unasked; the distances from a slot are
 * checked to be at least 1 and at most `at`, and so is r1 before it is used;
 * r0 is one of those, or `at` starts no lower than it, and `at` only grows
 * from one match to the next; the words that lengths are counted by end
 * inside src, and begin inside it going back; and each match takes three
 * triples, for which there is room as long as `out` has not passed `full`.
 *
 * T is u8 for triples with a distance, and u32 for ones with zstd's offset
 * value in its place; `recent` are then its decoder's: a distance that is
 * recent[0] after no literals has no short name and is told in full.
 */
internal func parse_fast[T][m: Matcher, start: i64, end: i64] return[i64] {
    expr cap   = m.triples.len as i64;
    expr size  = m.src.len as i64;
    set m.next = end;
    if[start < 0 || end > size || end - start < 12 || m.head.len == 0 || cap < 3] { return 0; };
    mut count: i64 = 0;
    if[m.recent[0] < 1] { return 0; };
    @unsafe {
        expr shift   = m.shift;
        expr factor  = HASH << m.drop;
        expr far     = m.max_distance;
        expr max_len = m.max_len;
        expr src_at  = bitcast[addr[m.src[0]], i64];
        expr head_at = bitcast[addr[m.head[0]], i64];
        expr first   = bitcast[addr[m.triples[0]], i64];
        expr full    = first +% ((cap -% 3) << 2);
        expr stop    = if_less[end -% 9, size -% 13]; // a match has twelve bytes to compare
        mut out      = first;
        mut r0       = m.recent[0];
        mut r1       = m.recent[1];
        mut r2       = m.recent[2];
        mut anchor   = start;
        mut at       = start;
        if[at < r0] { set at = r0; }; // from here on r0 leads into src
        limit[at < stop] {
            // The search, two positions at a time, and once for both whether
            // the latest distance works again after them.
            mut distance = 0;
            mut fill     = 0; // what to enter of the match besides its end
            limit[at < stop] {
                expr here            = src_at +% at;
                expr word            = peek64[here];
                expr hash            = word *% factor;
                expr slot            = raw_at[head_at +% (((hash >> shift) << 2) as[truncate, i64])];
                expr e               = deref[slot, u32] as u64;
                expr now             = entry_of[at +% 1, hash];
                set deref[slot, u32] = (now & 0xffffffff) as u32;
                if[peek32[here +% 2 -% r0] == (((word >> 16) & 0xffffffff) as u32)] {
                    expr hash1 = peek64[src_at +% at +% 1] *% factor;
                    set deref[
                        raw_at[head_at +% (((hash1 >> shift) << 2) as[truncate, i64])],
                        u32,
                    ] = (entry_of[at +% 1 +% 1, hash1] & 0xffffffff) as u32;
                    set at       = at +% 2;
                    set fill     = at;
                    set distance = r0;
                    break;
                };
                if[((now -% e) & 255) == 0] {
                    expr d = (((now -% e) >> 8) & 0xffffff) as[truncate, i64];
                    if[((d -% 1) as[truncate, u64]) < (if_less[far, at] as[truncate, u64]) && peek32[here +% 0 -% d] == ((word & 0xffffffff) as u32)] {
                        expr hash1 = peek64[src_at +% at +% 1] *% factor;
                        set deref[
                            raw_at[head_at +% (((hash1 >> shift) << 2) as[truncate, i64])],
                            u32,
                        ] = (entry_of[at +% 1 +% 1, hash1] & 0xffffffff) as u32;
                        set distance = d;
                        break;
                    };
                };
                expr hash2            = peek64[here +% 1] *% factor;
                expr slot2            = raw_at[head_at +% (((hash2 >> shift) << 2) as[truncate, i64])];
                expr e2               = deref[slot2, u32] as u64;
                expr now2             = entry_of[at +% 2, hash2];
                set deref[slot2, u32] = (now2 & 0xffffffff) as u32;
                if[((now2 -% e2) & 255) == 0] {
                    expr d = (((now2 -% e2) >> 8) & 0xffffff) as[truncate, i64];
                    if[((d -% 1) as[truncate, u64]) < (if_less[far, at] as[truncate, u64]) && peek32[here +% 1 -% d] == (((word >> 8) & 0xffffffff) as u32)] {
                        set at       = at +% 1;
                        set distance = d;
                        break;
                    };
                };
                set at = at +% 2 +% ((at -% anchor) >> STRIDE);
            };
            if[distance == 0] { break; };
            if[fill == 0] { set fill = at +% 2; };
            limit {
                // how far it goes on, eight bytes at a time
                mut tail = end;
                if[T == u8] { set tail = if_less[end, at +% max_len]; };
                mut n      = at +% 4;
                expr ahead = peek64[src_at +% n] ^^ peek64[src_at +% n -% distance];
                if[ahead != 0] {
                    set n = n +% (integers::ctz[ahead] >> 3);
                } else {
                    set n = n +% 8;
                    limit {
                        if[n +% 8 > size] {
                            limit[n < tail && deref[raw_at[src_at +% n], u8] == deref[raw_at[src_at +% n -% distance], u8]] { set n = n +% 1; };
                            break;
                        };
                        expr diff = peek64[src_at +% n] ^^ peek64[src_at +% n -% distance];
                        if[diff != 0] {
                            set n = n +% (integers::ctz[diff] >> 3);
                            break;
                        };
                        set n = n +% 8;
                        if[n >= tail] { break; };
                    };
                };
                expr after = if_less[n, tail];
                // and back, by `room` at most, eight at a time as well while
                // there are as many
                if[at > anchor] {
                    mut room = at -% anchor;
                    if[T == u8] { set room = if_less[after -% anchor, max_len] -% (after -% at); };
                    set room = if_less[room, at -% distance];
                    if[at -% distance >= 8] {
                        limit {
                            expr diff = peek64[src_at +% at -% 8] ^^ peek64[src_at +% at -% 8 -% distance];
                            expr back = if_less[(integers::clz[diff] >> 3) as i64, room];
                            set at    = at -% back;
                            set room  = room -% back;
                            if[back < 8 || at -% distance < 8] { break; };
                        };
                    };
                    // up to seven more where src begins
                    if[at -% distance < 8] {
                        limit[room > 0 && deref[raw_at[src_at +% at -% 1], u8] == deref[raw_at[src_at +% at -% 1 -% distance], u8]] {
                            set at   = at -% 1;
                            set room = room -% 1;
                        };
                    };
                };
                set deref[raw_at[out], u32]      = ((at -% anchor) & 0xffffffff) as u32;
                set deref[raw_at[out +% 4], u32] = ((after -% at) & 0xffffffff) as u32;
                if[T == u8] {
                    set deref[raw_at[out +% 8], u32] = (distance & 0xffffffff) as u32;
                    if[distance != r0] {
                        if[distance != r1] { set r2 = r1; };
                        set r1 = r0;
                        set r0 = distance;
                    };
                } else {
                    expr off  = (at == anchor) as i64;
                    mut value = 1;
                    if[distance != r0 || off == 1] {
                        set value = distance +% 3;
                        set r2    = r1;
                        set r1    = r0;
                        set r0    = distance;
                    };
                    set deref[raw_at[out +% 8], u32] = (value & 0xffffffff) as u32;
                };
                set out    = out +% 12;
                set at     = after;
                set anchor = after;
                limit {
                    if[out > full] {
                        set m.next = at;
                        set at     = end; // which ends the search as well
                        break;
                    };
                    if[at > stop] { break; };
                    // the third byte of the match, and the last but one
                    expr h1 = peek64[src_at +% fill] *% factor;
                    expr h2 = peek64[src_at +% at -% 2] *% factor;
                    set deref[
                        raw_at[head_at +% (((h1 >> shift) << 2) as[truncate, i64])],
                        u32,
                    ] = (entry_of[fill +% 1, h1] & 0xffffffff) as u32;
                    set deref[
                        raw_at[head_at +% (((h2 >> shift) << 2) as[truncate, i64])],
                        u32,
                    ] = (entry_of[at -% 1, h2] & 0xffffffff) as u32;
                    // the distance before this one often works right away, and as
                    // no literals are between, it is always the first value
                    if[((r1 -% 1) as[truncate, u64]) >= (at as[truncate, u64]) || peek32[src_at +% at] != peek32[src_at +% at -% r1]] { break; };
                    set distance = r1;
                    set r1       = r0;
                    set r0       = distance;
                    mut limit_   = end;
                    if[T == u8] { set limit_ = if_less[end, at +% max_len]; };
                    mut k    = at +% 4;
                    mut diff = peek64[src_at +% k] ^^ peek64[src_at +% k -% distance];
                    limit[diff == 0] {
                        set k = k +% 8;
                        if[k >= limit_] { break; };
                        if[k +% 8 > size] {
                            limit[k < limit_ && deref[raw_at[src_at +% k], u8] == deref[raw_at[src_at +% k -% distance], u8]] { set k = k +% 1; };
                            break;
                        };
                        set diff = peek64[src_at +% k] ^^ peek64[src_at +% k -% distance];
                    };
                    if[diff != 0] { set k = k +% (integers::ctz[diff] >> 3); };
                    expr till                        = if_less[k, limit_];
                    set deref[raw_at[out], u32]      = 0;
                    set deref[raw_at[out +% 4], u32] = ((till -% at) & 0xffffffff) as u32;
                    if[T == u8] {
                        set deref[raw_at[out +% 8], u32] = (distance & 0xffffffff) as u32;
                    } else {
                        set deref[raw_at[out +% 8], u32] = 1;
                    };
                    set out    = out +% 12;
                    set fill   = at +% 2;
                    set at     = till;
                    set anchor = till;
                };
                break;
            };
        };
        set m.recent[0] = r0;
        set m.recent[1] = r1;
        set m.recent[2] = r2;
        set count       = (out -% first) >> 2;
    };
    return count / 3;
}

/*
 * parse for the level between: of the latest position with the same eight
 * bytes and the latest with the same few, the first that is there, or a long
 * one at the next byte before a short one; and after a match, the distance
 * before it, for as long as it works.
 *
 * The raw loads and stores rest on what they do in parse_fast; there are two
 * tables here, and hashes are below head.len and chain.len, for which
 * matcher_new picks the shifts.
 */
internal func parse_double[T][m: Matcher, start: i64, end: i64] return[i64] {
    expr cap   = m.triples.len as i64;
    expr size  = m.src.len as i64;
    set m.next = end;
    if[start < 0 || end > size || end - start < 12 || m.head.len == 0 || m.chain.len == 0 || cap < 3] { return 0; };
    mut count: i64 = 0;
    if[m.recent[0] < 1] { return 0; };
    @unsafe {
        expr long_shift  = m.shift;
        expr short_shift = m.chain_shift;
        expr factor      = HASH << m.drop;
        expr far         = m.max_distance;
        expr max_len     = m.max_len;
        expr src_at      = bitcast[addr[m.src[0]], i64];
        expr long_at     = bitcast[addr[m.head[0]], i64];
        expr short_at    = bitcast[addr[m.chain[0]], i64];
        expr first       = bitcast[addr[m.triples[0]], i64];
        expr full        = first +% ((cap -% 3) << 2);
        expr stop        = if_less[end -% 9, size -% 13]; // a match has twelve bytes to compare
        mut out          = first;
        mut r0           = m.recent[0];
        mut r1           = m.recent[1];
        mut r2           = m.recent[2];
        mut anchor       = start;
        mut at           = start;
        if[at < r0] { set at = r0; }; // from here on r0 leads into src
        limit[at < stop] {
            mut distance: i64 = 0;
            mut short         = false;
            mut fill: i64     = 0; // what to enter of the match besides its end
            limit[at < stop] {
                expr here                  = src_at +% at;
                expr word                  = peek64[here];
                expr long_hash             = word *% HASH;
                expr short_hash            = word *% factor;
                expr long_slot             = raw_at[long_at +% (((long_hash >> long_shift) << 2) as[truncate, i64])];
                expr short_slot            = raw_at[short_at +% (((short_hash >> short_shift) << 2) as[truncate, i64])];
                expr long_e                = deref[long_slot, u32] as u64;
                expr short_e               = deref[short_slot, u32] as u64;
                expr long_now              = entry_of[at +% 1, long_hash];
                expr short_now             = entry_of[at +% 1, short_hash];
                set deref[long_slot, u32]  = (long_now & 0xffffffff) as u32;
                set deref[short_slot, u32] = (short_now & 0xffffffff) as u32;
                if[peek32[here +% 2 -% r0] == (((word >> 16) & 0xffffffff) as u32)] {
                    set at       = at +% 2;
                    set fill     = at;
                    set distance = r0;
                    break;
                };
                if[((long_now -% long_e) & 255) == 0] {
                    expr d = (((long_now -% long_e) >> 8) & 0xffffff) as[truncate, i64];
                    if[((d -% 1) as[truncate, u64]) < (if_less[far, at] as[truncate, u64]) && peek64[here -% d] == word] {
                        set distance = d;
                        break;
                    };
                };
                if[((short_now -% short_e) & 255) == 0] {
                    expr d = (((short_now -% short_e) >> 8) & 0xffffff) as[truncate, i64];
                    if[((d -% 1) as[truncate, u64]) < (if_less[far, at] as[truncate, u64]) && peek32[here -% d] == ((word & 0xffffffff) as u32)] {
                        set distance = d;
                        set short    = true;
                        break;
                    };
                };
                expr word2                  = peek64[here +% 1];
                expr long_hash2             = word2 *% HASH;
                expr short_hash2            = word2 *% factor;
                expr long_slot2             = raw_at[long_at +% (((long_hash2 >> long_shift) << 2) as[truncate, i64])];
                expr short_slot2            = raw_at[short_at +% (((short_hash2 >> short_shift) << 2) as[truncate, i64])];
                expr long_e2                = deref[long_slot2, u32] as u64;
                expr short_e2               = deref[short_slot2, u32] as u64;
                expr long_now2              = entry_of[at +% 2, long_hash2];
                expr short_now2             = entry_of[at +% 2, short_hash2];
                set deref[long_slot2, u32]  = (long_now2 & 0xffffffff) as u32;
                set deref[short_slot2, u32] = (short_now2 & 0xffffffff) as u32;
                if[((long_now2 -% long_e2) & 255) == 0] {
                    expr d = (((long_now2 -% long_e2) >> 8) & 0xffffff) as[truncate, i64];
                    if[((d -% 1) as[truncate, u64]) < (if_less[far, at] as[truncate, u64]) && peek64[here +% 1 -% d] == word2] {
                        set at       = at +% 1;
                        set distance = d;
                        break;
                    };
                };
                if[((short_now2 -% short_e2) & 255) == 0] {
                    expr d = (((short_now2 -% short_e2) >> 8) & 0xffffff) as[truncate, i64];
                    if[((d -% 1) as[truncate, u64]) < (if_less[far, at] as[truncate, u64]) && peek32[here +% 1 -% d] == ((word2 & 0xffffffff) as u32)] {
                        set at       = at +% 1;
                        set distance = d;
                        set short    = true;
                        break;
                    };
                };
                set at = at +% 2 +% ((at -% anchor) >> 8);
            };
            if[distance == 0] { break; };
            if[fill == 0] {
                set fill = at +% 2;
                if[!short && at < stop] {
                    expr hash = peek64[src_at +% at +% 1] *% HASH;
                    set deref[
                        raw_at[long_at +% (((hash >> long_shift) << 2) as[truncate, i64])],
                        u32,
                    ] = (entry_of[at +% 2, hash] & 0xffffffff) as u32;
                };
            };
            if[short && at < stop] {
                // perhaps a long one begins at the next byte
                expr after           = peek64[src_at +% at +% 1];
                expr hash            = after *% HASH;
                expr slot            = raw_at[long_at +% (((hash >> long_shift) << 2) as[truncate, i64])];
                expr e               = deref[slot, u32] as u64;
                expr now             = entry_of[at +% 2, hash];
                set deref[slot, u32] = (now & 0xffffffff) as u32;
                if[((now -% e) & 255) == 0] {
                    expr d = (((now -% e) >> 8) & 0xffffff) as[truncate, i64];
                    if[((d -% 1) as[truncate, u64]) < (if_less[far, at] as[truncate, u64]) && peek64[src_at +% at +% 1 -% d] == after] {
                        // it has eight bytes; the short one may go on longer
                        expr more  = peek64[src_at +% at +% 4] ^^ peek64[src_at +% at +% 4 -% distance];
                        mut better = true;
                        if[more == 0 || integers::ctz[more] >= 40] {
                            mut a = at +% 4;
                            mut b = at +% 9;
                            limit[a < stop && peek64[src_at +% a] == peek64[src_at +% a -% distance]] { set a = a +% 8; };
                            set a = a +% (integers::ctz[(peek64[src_at +% a] ^^ peek64[src_at +% a -% distance]) | (1 << 63)] >> 3);
                            limit[b < stop && peek64[src_at +% b] == peek64[src_at +% b -% d]] { set b = b +% 8; };
                            set b      = b +% (integers::ctz[(peek64[src_at +% b] ^^ peek64[src_at +% b -% d]) | (1 << 63)] >> 3);
                            set better = b > a;
                        };
                        if[better] {
                            set at       = at +% 1;
                            set distance = d;
                        };
                    };
                };
            };
            limit {
                // how far it goes on, eight bytes at a time
                mut tail = end;
                if[T == u8] { set tail = if_less[end, at +% max_len]; };
                mut n      = at +% 4;
                expr ahead = peek64[src_at +% n] ^^ peek64[src_at +% n -% distance];
                if[ahead != 0] {
                    set n = n +% (integers::ctz[ahead] >> 3);
                } else {
                    set n = n +% 8;
                    limit {
                        if[n +% 8 > size] {
                            limit[n < tail && deref[raw_at[src_at +% n], u8] == deref[raw_at[src_at +% n -% distance], u8]] { set n = n +% 1; };
                            break;
                        };
                        expr diff = peek64[src_at +% n] ^^ peek64[src_at +% n -% distance];
                        if[diff != 0] {
                            set n = n +% (integers::ctz[diff] >> 3);
                            break;
                        };
                        set n = n +% 8;
                        if[n >= tail] { break; };
                    };
                };
                expr after = if_less[n, tail];
                // and back, by `room` at most, eight at a time as well while
                // there are as many
                if[at > anchor] {
                    mut room = at -% anchor;
                    if[T == u8] { set room = if_less[after -% anchor, max_len] -% (after -% at); };
                    set room = if_less[room, at -% distance];
                    if[at -% distance >= 8] {
                        limit {
                            expr diff = peek64[src_at +% at -% 8] ^^ peek64[src_at +% at -% 8 -% distance];
                            expr back = if_less[(integers::clz[diff] >> 3) as i64, room];
                            set at    = at -% back;
                            set room  = room -% back;
                            if[back < 8 || at -% distance < 8] { break; };
                        };
                    };
                    // up to seven more where src begins
                    if[at -% distance < 8] {
                        limit[room > 0 && deref[raw_at[src_at +% at -% 1], u8] == deref[raw_at[src_at +% at -% 1 -% distance], u8]] {
                            set at   = at -% 1;
                            set room = room -% 1;
                        };
                    };
                };
                set deref[raw_at[out], u32]      = ((at -% anchor) & 0xffffffff) as u32;
                set deref[raw_at[out +% 4], u32] = ((after -% at) & 0xffffffff) as u32;
                if[T == u8] {
                    set deref[raw_at[out +% 8], u32] = (distance & 0xffffffff) as u32;
                    if[distance != r0] {
                        if[distance != r1] { set r2 = r1; };
                        set r1 = r0;
                        set r0 = distance;
                    };
                } else {
                    expr off  = (at == anchor) as i64;
                    mut value = 1;
                    if[distance != r0 || off == 1] {
                        if[distance == r1 && distance != r0] {
                            set value = 2 -% off;
                        } else {
                            set value = distance +% 3;
                            if[distance == r2 && distance != r0] { set value = 3 -% off; };
                            set r2 = r1;
                        };
                        set r1 = r0;
                        set r0 = distance;
                    };
                    set deref[raw_at[out +% 8], u32] = (value & 0xffffffff) as u32;
                };
                set out    = out +% 12;
                set at     = after;
                set anchor = after;
                if[out > full] {
                    set m.next = at;
                    set at     = end; // which ends the search as well
                    break;
                };
                if[at > stop] { break; };
                // the third byte of the match, and the last but one
                expr a  = peek64[src_at +% fill];
                expr b  = peek64[src_at +% at -% 2];
                expr h1 = a *% HASH;
                expr h2 = b *% HASH;
                expr h3 = a *% factor;
                expr h4 = b *% factor;
                set deref[
                    raw_at[long_at +% (((h1 >> long_shift) << 2) as[truncate, i64])],
                    u32,
                ] = (entry_of[fill +% 1, h1] & 0xffffffff) as u32;
                set deref[
                    raw_at[long_at +% (((h2 >> long_shift) << 2) as[truncate, i64])],
                    u32,
                ] = (entry_of[at -% 1, h2] & 0xffffffff) as u32;
                set deref[
                    raw_at[short_at +% (((h3 >> short_shift) << 2) as[truncate, i64])],
                    u32,
                ] = (entry_of[fill +% 1, h3] & 0xffffffff) as u32;
                set deref[
                    raw_at[short_at +% (((h4 >> short_shift) << 2) as[truncate, i64])],
                    u32,
                ] = (entry_of[at -% 1, h4] & 0xffffffff) as u32;
                // the distance before this one often works right away
                if[((r1 -% 1) as[truncate, u64]) >= (at as[truncate, u64]) || peek32[src_at +% at] != peek32[src_at +% at -% r1]] { break; };
                set fill     = at +% 2;
                set distance = r1;
            };
        };
        set m.recent[0] = r0;
        set m.recent[1] = r1;
        set m.recent[2] = r2;
        set count       = (out -% first) >> 2;
    };
    return count / 3;
}
