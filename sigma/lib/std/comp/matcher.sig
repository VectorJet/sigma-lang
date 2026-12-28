/*
 * std/comp/matcher — the LZ77 half of the zstd, brotli and LZMA encoders: it
 * turns a stretch of the input into (literals, match length, distance)
 * triples. How it looks for matches depends on the level:
 *
 *   1, 2   one table of the latest position by hash
 *   3      two of them, by a long and by a short stretch of bytes
 *   4 on   rows: a hash picks 16 or 32 positions, and a byte of each one's
 *          hash, all in one place, says which are worth a look; from 7 on
 *          the sixth byte at each position says so too
 *
 * Level 4 takes the first match it finds; the ones above look ahead for a
 * better one. The searches of levels 1 to 5 are in fast and greedy.
 *
 * All of it is in one slice of u32 the caller owns. More of it buys larger
 * tables, up to what the input or the format can use:
 *
 *   triples | head (at most half the window) | chain (at most the window)
 *
 * The tables are head; head for the long and chain for the short; and head
 * for the bytes, chain for the positions.
 *
 * On levels 1 to 3 an entry has the low 24 bits of a position + 1, and above
 * them eight more bits of the hash. When those differ there is no match, and
 * no need to load the place from src, which is what takes the time. The
 * distance follows from 24 bits because windows are 2^23 at most there. An
 * entry older than that may seem to lead somewhere near; it leads into src
 * all the same, and comparing the bytes settles it.
 */

mode[functional];

use[std::comp::error];
use[std::core::integers];
use[FETCHES_LINES, fetch_line, fetch_row, masks_by_words, masks_of_16, masks_of_32, tags_of_16 from std::comp::rows];
use[UNALIGNED, if_less, match_len, peek32, peek64 from std::comp::wire];
use[raw_at from std::core::memory];
use[parse_double, parse_fast from std::comp::fast];
use[parse_greedy, parse_near from std::comp::greedy];

const MIN_MATCHER_WORK: i64 = 16384;

private const FEW_TRIPLES: i64    = 4096;
private const MANY_TRIPLES: i64   = 16384;
private const MIN_WINDOW_LOG: i64 = 10;

// the last levels that run parse_fast and parse_double
private const FAST_LEVEL: i64   = 2;
private const DOUBLE_LEVEL: i64 = 3;
// the last that takes the first match it finds: parse_near, or for zstd
// parse_greedy
private const NEAR_LEVEL: i64 = 5;
// the first with rows that also have the sixth byte at each place
private const WIDE_LEVEL: i64 = 7;

// three more: 3 with a larger table, 9 the same, and 3 with still larger ones
const LARGE_THREE: i64   = 10;
const SLOW_NINE: i64     = 11;
const LARGEST_THREE: i64 = 12;

// A hash is the high bits of a product with the bytes hashed, which are first
// shifted to the top of the word to be rid of the rest.
const HASH: u64                = 0x9E3779B185EBCA87;
private const FOUR_BYTES: u32  = 32;
private const FIVE_BYTES: u32  = 24;
private const SIX_BYTES: u32   = 16;
private const SEVEN_BYTES: u32 = 8;

// inputs up to this long are searched for four-byte matches at every level
private const SMALL: i64 = 16384;
// and for zstd from level 5 on, half as much on 5: up to 2% smaller, while
// longer sources, and other levels and formats, are better off with five
private const SMALL_VALUED: i64 = 262144;

// inputs up to this long always have the rows of their level
private const SMALL_ROWS: i64 = 524288;

// more than this has long matches enough for the first levels to look for those alone
private const SEVENS_FROM: i64 = 262144;

const TAG_BITS: i64      = 8;
private const SIXTH: u32 = 40; // where the sixth byte of a word is
private const AHEAD: i64 = 16; // rows are fetched this many positions early; a power of two

// by level, 0 to 9, LARGE_THREE, SLOW_NINE and LARGEST_THREE: how many candidates to try, how many
// positions ahead to look for something better, and the length that ends the search
private expr DEPTH: array[i64, 13] = [1, 1, 1, 1, 8, 10, 8, 15, 15, 31, 1, 31, 1];
private expr LAZY: array[i64, 13]  = [0, 0, 0, 0, 0, 1, 1, 1, 2, 2, 0, 2, 0];
private expr NICE: array[i64, 13]  = [16, 16, 24, 32, 48, 64, 128, 192, 273, 512, 32, 512, 32];
// positions in a row, as a power of two
private expr ROW: array[i64, 13] = [4, 4, 4, 4, 4, 4, 4, 4, 4, 5, 4, 5, 4];

// and how large, as powers of two, the window (2^23 at most for levels 1 to 3)
// and the tables may get: a fast level is only fast while its tables stay in
// the cache
private expr WINDOW: array[i64, 13] = [19, 19, 20, 21, 21, 21, 22, 23, 24, 24, 21, 24, 21];
private expr HEADS: array[i64, 13]  = [14, 14, 16, 16, 0, 0, 0, 0, 0, 0, 17, 0, 18];
private expr CHAINS: array[i64, 13] = [0, 0, 0, 15, 17, 18, 21, 19, 21, 20, 16, 22, 18];

store Matcher {
    src:          slice[u8];
    mut triples:  mut slice[u32]; // literals, length, distance
    mut head:     mut slice[u32]; // tables of positions + 1, 0 for none;
    mut chain:    mut slice[u32]; // see above for what is in which
    window_log:   i64;
    shift:        u32;            // product -> index into head ...
    chain_shift:  u32;            // ... into chain, or row and tag
    drop:         u32;            // the shift that leaves the bytes hashed
    max_distance: i64;
    max_len:      i64;
    level:        i64;
    mut depth:    i64; // of DEPTH, NICE and ROW, those for level
    mut second:   i64; // like depth, where parse_greedy has a match in hand
    nice:         i64;
    row_log:      i64;
    mut twice:    bool;          // parse_greedy looks two bytes ahead, not one
    mut eager:    i64;           // see parse_rows; 0 for not at all
    mut content:  i64;           // from this length on, no looking ahead for a better match
    mut valued:   bool;          // zstd: triples with offset values, see parse_fast; not from WIDE_LEVEL on
    mut next:     i64;           // the first position not in the tables
    mut recent:   array[i64, 3]; // the distances used last, latest first

    /*
     * Enter the positions before `stop` into the rows. A row is a ring:
     * byte 0 of its tags is the place filled last, and the places fill from
     * the highest down to 1, so upwards from there they get older.
     *
     * The checks up front cover the loop: matcher_new picks chain_shift so
     * that a row's number is below chain.len >> row_log, and head has a byte
     * for each entry of chain, or two from WIDE_LEVEL on; the last word loaded ends inside src.
     */
    op insert_to[self: Matcher, stop: i64] {
        expr last = if_less[stop, (self.src.len as i64) - 7];
        mut at    = self.next;
        if[stop > at] { set self.next = stop; };
        if[at < 0 || at >= last || self.head.len == 0 || self.chain.len == 0] { return; };
        expr row_log = ROW[self.level];
        expr wide    = has_sixths[self.level] as i64;
        expr shift   = self.chain_shift;
        expr drop    = self.drop;
        expr places  = (1 << row_log) - 1;
        // of a long match, only both ends are worth it
        mut skip_at = last;
        if[last - at > 384] { set skip_at = at + 96; };
        @unsafe {
            expr src_at   = bitcast[addr[self.src[0]], i64];
            expr tags_at  = bitcast[addr[self.head[0]], i64];
            expr chain_at = bitcast[addr[self.chain[0]], i64];
            limit[at < last] {
                if[at == skip_at] { set at = last -% 32; };
                expr word  = peek64[src_at +% at];
                expr hash  = (((word << drop) *% HASH) >> shift) as[truncate, i64];
                expr first = (hash >> TAG_BITS) << row_log;
                expr tags  = tags_at +% (first << wide);
                mut place  = ((deref[raw_at[tags], u8] as i64) -% 1) & places;
                if[place == 0] { set place = places; };
                set deref[raw_at[tags], u8] = (place & 255) as u8;
                if[wide == 1] { set deref[raw_at[tags +% places +% 1 +% place], u8] = ((word >> SIXTH) & 255) as u8; };
                set deref[raw_at[tags +% place], u8]                        = (hash & 255) as u8;
                set at                                                      = at +% 1;
                set deref[raw_at[chain_at +% ((first +% place) << 2)], u32] = (at & 0xffffffff) as u32;
            };
        };
    }

    // the largest of the recent distances, or more than any if one is none
    op recent_max[self: Matcher] return[i64] {
        mut most: i64 = 1;
        over[k = 0 until 3] {
            if[self.recent[k] < 1] { return 0x7fffffffffffffff; };
            if[self.recent[k] > most] { set most = self.recent[k]; };
        };
        return most;
    }

    // make d the most recent distance
    op use_distance[self: Matcher, d: i64] {
        if[self.recent[0] == d] { return; };
        if[self.recent[1] != d] { set self.recent[2] = self.recent[1]; };
        set self.recent[1] = self.recent[0];
        set self.recent[0] = d;
    }

    /*
     * Cut src[start until end] into triples; what follows the last match is
     * left as literals. Stops early when the triples are full. Returns how
     * many there are; `next` is then where the stretch ended.
     */
    op parse[self: Matcher, start: i64, end: i64] return[i64] {
        if[self.level <= FAST_LEVEL] {
            if[self.valued] { return parse_fast[u32][self, start, end]; };
            return parse_fast[u8][self, start, end];
        };
        if[has_two[self.level]] {
            if[self.valued] { return parse_double[u32][self, start, end]; };
            return parse_double[u8][self, start, end];
        };
        if[self.valued && !has_sixths[self.level]] {
            if[self.level <= NEAR_LEVEL] { return parse_greedy[u8][self, start, end]; };
            if[self.twice] { return parse_greedy[u32][self, start, end]; };
            return parse_greedy[u16][self, start, end];
        };
        if[self.level <= NEAR_LEVEL] { return parse_near[self, start, end]; };
        if[!has_sixths[self.level]] { return parse_rows[u8][self, start, end]; };
        if[self.row_log == 4] { return parse_rows[u16][self, start, end]; };
        return parse_rows[u32][self, start, end];
    }
}

/*
 * Put the hashes of the AHEAD positions from `next` on into `ring`, as far as
 * there are eight bytes to hash, and have the rows they lead to fetched.
 */
// unsafe: `ring` must have AHEAD words, and next >= 0
private @unsafe func fill_ring[T][m: Matcher, ring: i64, next: i64] {
    expr factor   = HASH << m.drop;
    expr shift    = m.chain_shift;
    expr src_at   = bitcast[addr[m.src[0]], i64];
    expr tags_at  = bitcast[addr[m.head[0]], i64];
    expr chain_at = bitcast[addr[m.chain[0]], i64];
    expr until    = if_less[next +% AHEAD, (m.src.len as i64) -% 7];
    mut at        = next;
    limit[at < until] {
        expr hash                                                 = (peek64[src_at +% at] *% factor) >> shift;
        set deref[raw_at[ring +% ((at & (AHEAD - 1)) << 3)], u64] = hash;
        fetch[T][tags_at, chain_at, hash];
        set at = at +% 1;
    };
}

// have the row for this hash fetched
// unsafe: only a hint
private @unsafe func fetch[T][tags_at: i64, chain_at: i64, hash: u64] {
    expr first = ((hash >> (TAG_BITS as u64)) as i64) << row_bits[T][];
    expr row   = chain_at +% (first << 2);
    mut tags   = tags_at +% first;
    if[T != u8] { set tags = tags +% first; };
    if[!FETCHES_LINES] {
        fetch_row[tags, row, row +% (4 << row_bits[T][]) -% 4];
        return;
    };
    fetch_line[tags];
    fetch_line[row];
    // a row begins where a line does; those of 16 are one line
    if[T == u32] { fetch_line[row +% 64]; };
}

/*
 * How wide rows are, by the type that stands for them: u8 for 16 places, u16
 * for as many with sixth bytes, u32 for 32 with sixth bytes. As a power of two.
 */
private isolated func row_bits[T][] return[i64] {
    if[T == u32] { return 5; };
    return 4;
}

/*
 * Enter the positions before q into the rows, as in insert_to. `ring` has the
 * hashes of the next AHEAD positions from m.next on, whose rows are being
 * fetched, and does afterwards.
 */
// unsafe: `ring` must have AHEAD words, and head and chain must not be empty
private @unsafe func enter[T][m: Matcher, ring: i64, q: i64] {
    expr hash_end = (m.src.len as i64) -% 7; // from here on there are no eight bytes
    expr last     = if_less[q, hash_end];
    mut next      = m.next;
    if[last -% next > 384] {
        // of a long match, only both ends are worth it
        m.insert_to[next +% 96];
        set next = last -% 32;
        fill_ring[T][m, ring, next];
    };
    expr places   = (1 << row_bits[T][]) -% 1;
    expr factor   = HASH << m.drop;
    expr shift    = m.chain_shift;
    expr later_at = bitcast[addr[m.src[0]], i64] +% AHEAD;
    expr tags_at  = bitcast[addr[m.head[0]], i64];
    expr chain_at = bitcast[addr[m.chain[0]], i64];
    expr more     = if_less[last, hash_end -% AHEAD];
    limit[next < last] {
        expr slot = raw_at[ring +% ((next & (AHEAD - 1)) << 3)];
        expr hash = deref[slot, u64] as[truncate, i64];
        if[next < more] {
            expr later           = (peek64[later_at +% next] *% factor) >> shift;
            set deref[slot, u64] = later;
            fetch[T][tags_at, chain_at, later];
        };
        expr first = (hash >> TAG_BITS) << row_bits[T][];
        mut tags   = tags_at +% first;
        if[T != u8] { set tags = tags +% first; };
        mut place = ((deref[raw_at[tags], u8] as i64) -% 1) & places;
        if[place == 0] { set place = places; };
        set deref[raw_at[tags], u8]          = (place & 255) as u8;
        set deref[raw_at[tags +% place], u8] = (hash & 255) as u8;
        if[T != u8] { set deref[
            raw_at[tags +% places +% 1 +% place],
            u8,
        ] = deref[raw_at[later_at +% next +% 5 -% AHEAD], u8]; };
        set next                                                    = next +% 1;
        set deref[raw_at[chain_at +% ((first +% place) << 2)], u32] = (next & 0xffffffff) as u32;
    };
    if[q > next] { set next = q; };
    set m.next = next;
}

/*
 * The best match at q by the latest distances, 0 for none: its length, from
 * bit 32 on the distance, and from bit 60 on which one it was.
 */
internal func try_recent[m: Matcher, q: i64, stop: i64] return[i64] {
    mut best: i64 = 0;
    mut gain: i64 = 0;
    over[k = 0 until 3] {
        expr d = m.recent[k];
        if[d > 0 && d <= q && d <= m.max_distance] {
            expr n = match_len[m.src, q - d, q, stop];
            if[n >= 3 && n * 4 - k * 2 > gain] {
                set best = n | (d << 32) | (k << 60);
                set gain = n * 4 - k * 2;
            };
        };
    };
    return best;
}

/*
 * Enter what is before q into the rows, then look through the row of q: the
 * best match there, the latest first, if it is longer than `least` and gains
 * more than `enough`: its length, and from bit 32 on the distance; 0 for none.
 */
// unsafe: as enter; q + least < stop <= src.len, least >= 3, and there must be eight bytes at q
private @unsafe func search_row[T][m: Matcher, ring: i64, q: i64, stop: i64, least: i64, enough: i64] return[i64] {
    if[m.next != q] { enter[T][m, ring, q]; };
    expr src_at   = bitcast[addr[m.src[0]], i64];
    expr tags_at  = bitcast[addr[m.head[0]], i64];
    expr chain_at = bitcast[addr[m.chain[0]], i64];
    expr places   = (1 << row_bits[T][]) -% 1;
    expr here     = src_at +% q;
    mut longest   = least;
    expr hash     = deref[raw_at[ring +% ((q & (AHEAD - 1)) << 3)], u64] as[truncate, i64];
    expr first    = (hash >> TAG_BITS) << row_bits[T][];
    mut tags      = tags_at +% first;
    if[T != u8] { set tags = tags +% first; };
    // a bit for every place with this tag, and one for every place
    // whose sixth byte is the one here
    expr all      = ((2 << places) -% 1) as u64;
    mut both: u64 = 0;
    mut going     = all; // without sixth bytes, all may go on
    if[T == u8] {
        if[UNALIGNED] {
            set both = tags_of_16[tags, hash & 255];
        } else {
            set both = masks_by_words[tags, 8, hash & 255, hash & 255];
        };
    } else {
        expr sixth = deref[raw_at[here +% 5], u8] as i64;
        if[!UNALIGNED] {
            set both = masks_by_words[tags, places +% 1, hash & 255, sixth];
        } elif[T == u32] {
            set both = masks_of_32[tags, hash & 255, sixth];
        } else {
            set both = masks_of_16[tags, hash & 255, sixth];
        };
        set going = (both >> ((places +% 1) as[truncate, u64])) & all;
    };
    // Turned round so that the latest comes first. Place 0 is no place.
    expr latest = (deref[raw_at[tags], u8] as i64) & places;
    expr width  = (places +% 1) as[truncate, u64];
    mut hits    = both & all & ~(1 as u64);
    set hits    = ((hits | (hits << width)) >> (latest as u64)) & all;
    if[T != u8] {
        set going = ((going | (going << width)) >> (latest as u64)) & all;
        // to be longer than five bytes takes the sixth
        if[longest >= 5] { set hits = hits & going; };
    };
    expr row_at   = chain_at +% (first << 2);
    mut lost: i64 = 0;
    if[q +% AHEAD +% 8 <= (m.src.len as i64)] {
        // q itself goes in now that its row is at hand. It takes the place of
        // the oldest, which is kept: below, a distance of 0 stands for it.
        expr later                                               = (peek64[here +% AHEAD] *% (HASH << m.drop)) >> m.chain_shift;
        set deref[raw_at[ring +% ((q & (AHEAD - 1)) << 3)], u64] = later;
        fetch[T][tags_at, chain_at, later];
        mut place = (latest -% 1) & places;
        if[place == 0] { set place = places; };
        set deref[raw_at[tags], u8]          = (place & 255) as u8;
        set deref[raw_at[tags +% place], u8] = (hash & 255) as u8;
        if[T != u8] { set deref[raw_at[tags +% places +% 1 +% place], u8] = deref[raw_at[here +% 5], u8]; };
        set lost                                       = deref[raw_at[row_at +% (place << 2)], u32] as i64;
        set deref[raw_at[row_at +% (place << 2)], u32] = ((q +% 1) & 0xffffffff) as u32;
        set m.next                                     = q +% 1;
    };
    if[hits == 0] { return 0; };
    expr nice = m.nice;
    // farther back than this is too far, before src, or an empty place
    expr oldest   = if_less[m.max_distance, q] as[truncate, u64];
    mut best: i64 = 0;
    mut gain      = enough;
    mut tries     = m.depth;
    // Those farther back must be longer to gain as much, and the first is the
    // nearest, so this many bytes are not enough for any.
    mut nearest = q +% 1 -% (deref[raw_at[row_at +% (((latest +% integers::ctz[hits]) & places) << 2)], u32] as i64);
    if[nearest == 0] { set nearest = q +% 1 -% lost; };
    if[((nearest -% 1) as[truncate, u64]) >= oldest] { return 0; };
    expr short = (gain +% 63 -% integers::clz[nearest as[truncate, u64]]) >> 2;
    if[short > longest] {
        if[q +% short >= stop] { return 0; };
        set longest = short;
        if[short >= 5] { set hits = hits & going; };
    };
    // it must win on the last four bytes before the rest is compared
    mut tail = peek32[here +% longest -% 3];
    limit[hits != 0] {
        expr place = (latest +% integers::ctz[hits]) & places;
        set hits   = hits & (hits -% 1);
        mut d      = q +% 1 -% (deref[raw_at[row_at +% (place << 2)], u32] as i64);
        if[((d -% 1) as[truncate, u64]) >= oldest] {
            if[d != 0] { break; };
            set d = q +% 1 -% lost;
            if[((d -% 1) as[truncate, u64]) >= oldest] { break; };
        };
        if[peek32[here -% d +% longest -% 3] == tail] {
            mut n = q;
            limit {
                if[n +% 8 > stop] {
                    limit[n < stop && deref[raw_at[src_at +% n], u8] == deref[raw_at[src_at +% n -% d], u8]] { set n = n +% 1; };
                    break;
                };
                expr diff = peek64[src_at +% n] ^^ peek64[src_at +% n -% d];
                if[diff != 0] {
                    set n = n +% (integers::ctz[diff] >> 3);
                    break;
                };
                set n = n +% 8;
            };
            set n = n -% q;
            if[n > longest] {
                set longest = n;
                if[n >= 5] { set hits = hits & going; };
                expr worth = n *% 4 -% (63 -% integers::clz[d as[truncate, u64]]);
                // a four-byte match far away costs more than it saves
                if[worth > gain && worth > 0 && (n > 4 || d < 65536)] {
                    set best = n | (d << 32);
                    set gain = worth;
                };
                if[n >= nice || q +% n >= stop] { break; };
                set tail = peek32[here +% longest -% 3];
            };
        };
        set tries = tries -% 1;
        if[tries == 0] { break; };
    };
    return best;
}

/*
 * From `first_at` on, where no match has been found since `anchor`, go to the
 * first position that may have one, entering what is passed over: most have
 * none, and to see that takes much less than parse_rows keeps at hand. What
 * it stops at, for a match or because src is about to end, is not entered.
 */
// unsafe: as enter; first_at + 4 <= end <= src.len, and the recent distances are not 0 and lead into src
private @unsafe func pass_over[T][m: Matcher, ring: i64, first_at: i64, anchor: i64, end: i64] return[i64] {
    expr src_at   = bitcast[addr[m.src[0]], i64];
    expr tags_at  = bitcast[addr[m.head[0]], i64];
    expr chain_at = bitcast[addr[m.chain[0]], i64];
    expr factor   = HASH << m.drop;
    expr shift    = m.chain_shift;
    expr places   = (1 << row_bits[T][]) -% 1;
    expr stop     = if_less[end -% 5, (m.src.len as i64) -% 7 -% AHEAD];
    // what r0 has at the next byte is taken without a search, if at all
    expr r0 = m.recent[0];
    expr r1 = m.recent[1];
    expr r2 = m.recent[2];
    mut q   = first_at;
    enter[T][m, ring, q];
    limit[q < stop] {
        expr here = src_at +% q;
        expr word = peek32[here];
        expr a    = (((peek32[here -% r0] ^^ word) & 0xffffff) as i64) -% 1;
        expr b    = (((peek32[here -% r1] ^^ word) & 0xffffff) as i64) -% 1;
        expr c    = (((peek32[here -% r2] ^^ word) & 0xffffff) as i64) -% 1;
        if[(a | b | c) < 0] { break; };
        if[peek32[here +% 1 -% r0] == peek32[here +% 1]] { break; };
        expr slot  = raw_at[ring +% ((q & (AHEAD - 1)) << 3)];
        expr hash  = deref[slot, u64] as[truncate, i64];
        expr first = (hash >> TAG_BITS) << row_bits[T][];
        mut tags   = tags_at +% first;
        if[T != u8] { set tags = tags +% first; };
        mut both: u64 = 0;
        if[T == u8] {
            if[UNALIGNED] {
                set both = tags_of_16[tags, hash & 255];
            } else {
                set both = masks_by_words[tags, 8, hash & 255, hash & 255];
            };
        } else {
            expr sixth = deref[raw_at[here +% 5], u8] as i64;
            if[!UNALIGNED] {
                set both = masks_by_words[tags, places +% 1, hash & 255, sixth];
            } elif[T == u32] {
                set both = masks_of_32[tags, hash & 255, sixth];
            } else {
                set both = masks_of_16[tags, hash & 255, sixth];
            };
        };
        // place 0 is no place
        if[(both & (((2 << places) -% 2) as u64)) != 0] { break; };

        expr later           = (peek64[here +% AHEAD] *% factor) >> shift;
        set deref[slot, u64] = later;
        fetch[T][tags_at, chain_at, later];
        mut place = ((deref[raw_at[tags], u8] as i64) -% 1) & places;
        if[place == 0] { set place = places; };
        set deref[raw_at[tags], u8]          = (place & 255) as u8;
        set deref[raw_at[tags +% place], u8] = (hash & 255) as u8;
        if[T != u8] { set deref[raw_at[tags +% places +% 1 +% place], u8] = deref[raw_at[here +% 5], u8]; };
        expr stride                                                 = (q -% anchor) >> 8;
        set q                                                       = q +% 1;
        set deref[raw_at[chain_at +% ((first +% place) << 2)], u32] = (q & 0xffffffff) as u32;
        if[stride != 0] {
            set m.next = q;
            set q      = q +% stride;
            if[q +% 4 > end] { return q; }; // the next block is still to be entered
            enter[T][m, ring, q];
        };
    };
    set m.next = q;
    return q;
}

/*
 * parse for the levels with rows. A search at one position enters the ones
 * before it into the rows first, see insert_to. If it finds something, up to
 * LAZY positions after it are searched as well, and a clearly better match
 * there is the new one to beat.
 *
 * What the raw loads rest on: a search is at `q`, q + 4 <= end <= src.len,
 * and looks at rows only when q + 8 <= src.len; candidates and distances lead
 * to places before q; and at q + longest - 3 begin four bytes inside src,
 * since q + longest < stop. Rows are as in insert_to; T is u16 for the wide
 * ones, with two bytes a place, and u8 for the others. ahead_of is the ring
 * of `enter`.
 */
private func parse_rows[T][m: Matcher, start: i64, end: i64] return[i64] {
    expr size = m.src.len as i64;
    if[start < 0 || end > size || end - start < 4 || m.head.len == 0 || m.chain.len == 0 || m.next < 0 || m.triples.len < 3] {
        m.insert_to[end];
        return 0;
    };
    expr cap      = m.triples.len as i64;
    expr lazy     = LAZY[m.level];
    expr eager    = m.eager;
    expr content  = m.content;
    expr nice     = m.nice;
    expr max_len  = m.max_len;
    expr hash_end = size - 7; // from here on there are no eight bytes
    mut ahead_of: array[u64, 16];
    mut wide: i64 = 0;
    if[T != u8] { set wide = 1; };
    mut settled            = m.recent_max[]; // from here on all recent distances lead into src
    mut count: i64         = 0;
    mut anchor             = start;
    mut at                 = start;
    mut ahead: i64         = 0;
    mut best_len: i64      = 0;
    mut best_distance: i64 = 0;
    mut best_gain: i64     = 0;
    @unsafe {
        expr src_at  = bitcast[addr[m.src[0]], i64];
        expr triples = bitcast[addr[m.triples[0]], i64];
        expr ring    = bitcast[addr[ahead_of[0]], i64];
        fill_ring[T][m, ring, m.next];
        limit {
            expr q = at +% ahead;

            // A match at the next byte by the latest distance costs next to
            // nothing, and if it is `eager` bytes long it will do.
            if[ahead == 0 && eager != 0 && at +% 5 <= end] {
                expr d = m.recent[0];
                if[d > 0 && d <= at && peek32[src_at +% at +% 1 -% d] == peek32[src_at +% at +% 1]] {
                    expr n = match_len[m.src, at +% 1 -% d, at +% 1, if_less[end, at +% 1 +% max_len]];
                    if[n >= eager] {
                        expr out                         = triples +% (count << 2);
                        set deref[raw_at[out], u32]      = ((at +% 1 -% anchor) & 0xffffffff) as u32;
                        set deref[raw_at[out +% 4], u32] = (n & 0xffffffff) as u32;
                        set deref[raw_at[out +% 8], u32] = (d & 0xffffffff) as u32;
                        set count += 3;
                        set at     = at +% 1 +% n;
                        set anchor = at;
                        if[count + 3 > cap || at +% 4 > end] { break; };
                        continue;
                    };
                };
            };

            // the best match at q: first by the latest distances
            expr here         = src_at +% q;
            expr stop         = if_less[end, q +% max_len];
            mut len: i64      = 0;
            mut distance: i64 = 0;
            mut gain: i64     = 0;
            // One too short to beat what was found before is of no use, however near: a
            // better one has the last four bytes of a length above `beat`. That
            // costs the levels with narrow rows more than it saves.
            expr bar      = best_gain +% 1 +% ahead *% 3;
            expr beat     = bar >> 2;
            mut probe     = here;
            mut mask: u32 = 0xffffff;
            if[T != u8 && beat >= 3 && q +% beat < stop] {
                set probe = here +% beat -% 3;
                set mask  = 0xffffffff;
            };
            expr word = peek32[probe];
            expr r0   = m.recent[0];
            expr r1   = m.recent[1];
            expr r2   = m.recent[2];
            mut again = true;
            if[q >= settled] {
                // one branch for all three
                expr a    = (((peek32[probe -% r0] ^^ word) & mask) as i64) -% 1;
                expr b    = (((peek32[probe -% r1] ^^ word) & mask) as i64) -% 1;
                expr c    = (((peek32[probe -% r2] ^^ word) & mask) as i64) -% 1;
                set again = (a | b | c) < 0;
            };
            if[again] {
                expr found   = try_recent[m, q, stop];
                set len      = found & 0xffffffff;
                set distance = (found >> 32) & 0xfffffff;
                set gain     = len *% 4 -% (found >> 60) *% 2;
            };
            // then those in its row
            mut longest = len;
            if[longest < 3] { set longest = 3; };
            if[longest < beat] { set longest = beat; };
            if[longest < nice && q +% longest < stop && q < hash_end] {
                // nor is one from the row that would not be taken below
                mut enough = gain;
                if[ahead > 0 && enough < bar] { set enough = bar; };
                expr found = search_row[T][m, ring, q, stop, longest, enough];
                if[found != 0] {
                    set len      = found & 0xffffffff;
                    set distance = found >> 32;
                    set gain     = len *% 4 -% (63 -% integers::clz[distance as[truncate, u64]]);
                };
            };

            if[ahead == 0] {
                if[len == 0] {
                    // look less often where nothing has matched for long
                    set at = at +% 1 +% ((at -% anchor) >> 8);
                    if[at +% 4 > end] { break; };
                    if[at >= settled && nice > 3] {
                        set at = pass_over[T][m, ring, at, anchor, end];
                        if[at +% 4 > end] { break; };
                    };
                    continue;
                };
                set best_len      = len;
                set best_distance = distance;
                set best_gain     = gain;
            } elif[gain > bar] {
                set at            = q;
                set ahead         = 0;
                set best_len      = len;
                set best_distance = distance;
                set best_gain     = gain;
            };
            set ahead = ahead +% 1;
            if[ahead <= lazy && best_len < content && at +% ahead +% 4 <= end] { continue; };

            // it may have begun earlier
            limit[at > anchor && at > best_distance && best_len < max_len &&
                deref[raw_at[src_at +% at -% 1], u8] == deref[raw_at[src_at +% at -% 1 -% best_distance], u8]] {
                set at       = at -% 1;
                set best_len = best_len +% 1;
            };
            expr out                         = triples +% (count << 2);
            set deref[raw_at[out], u32]      = ((at -% anchor) & 0xffffffff) as u32;
            set deref[raw_at[out +% 4], u32] = (best_len & 0xffffffff) as u32;
            set deref[raw_at[out +% 8], u32] = (best_distance & 0xffffffff) as u32;
            set count += 3;
            if[best_distance != r0] {
                m.use_distance[best_distance];
                set settled = m.recent_max[];
            };
            set at        = at +% best_len;
            set anchor    = at;
            set ahead     = 0;
            set best_gain = 0;
            if[count + 3 > cap || at +% 4 > end] { break; };
        };
    };
    // the last stride may have led past the end
    m.insert_to[if_less[at, end]];
    if[count + 3 <= cap] { m.insert_to[end]; };
    return count / 3;
}

// whether it is a search by eight bytes and by five
private func has_two[level: i64] return[bool] {
    return level == DOUBLE_LEVEL || level == LARGE_THREE || level == LARGEST_THREE;
}

// whether rows have the sixth byte at each place
private func has_sixths[level: i64] return[bool] {
    return level >= WIDE_LEVEL && !has_two[level];
}

func clamp_level[level: i64] return[i64] {
    if[level < 1] { return 1; };
    if[level > 9] { return 9; };
    return level;
}

// The window an input of n bytes gets from `work` entries, as a power of two
private func fit_window[work: i64, n: i64, max_log: i64] return[i64] {
    mut log = MIN_WINDOW_LOG;
    limit[log < max_log && (1 << log) < n && 3 << log <= work] {
        set log += 1;
    };
    return log;
}

// How much work a window over all of n bytes takes, for windows of at most
// 2^max_log bytes.
func matcher_work[n: i64, max_log: i64] return[i64] {
    mut log = MIN_WINDOW_LOG;
    limit[log < max_log && (1 << log) < n] { set log += 1; };
    return MANY_TRIPLES * 3 + (3 << (log - 1));
}

// Whether matcher_new can be given these.
func check_input[src: slice[u8], work: slice[u32]] return[bool!error::CompError] {
    if[(work.len as i64) < MIN_MATCHER_WORK] {
        return Err[error::CompError.ScratchTooSmall];
    };
    // positions are kept in 32 bits
    if[src.len >= 4294967295] {
        return Err[error::CompError.WindowTooLarge];
    };
    return Ok[true];
}

/*
 * A matcher over src. check_input must have passed src and work; windows
 * stop at 2^max_log - reserve bytes and matches at max_len. rows_log is for
 * fewer entries in the rows than the level has: 2^rows_log for a long source,
 * which stay in the cache more often; 0 for what the level has. Only zstd
 * gives one, from level 5 on, and gets SMALL_VALUED with it.
 */
func matcher_new[
    src: slice[u8],
    work: mut slice[u32],
    level: i64,
    max_log: i64,
    reserve: i64,
    max_len: i64,
    rows_log: i64,
] return[Matcher from src, work] {
    mut triples = FEW_TRIPLES * 3;
    if[work.len > 262144] { set triples = MANY_TRIPLES * 3; };
    mut by = clamp_level[level];
    if[level >= LARGE_THREE && level <= LARGEST_THREE] { set by = level; };
    mut eager: i64 = 0;
    if[by <= NEAR_LEVEL] { set eager = 4; };
    expr log   = fit_window[(work.len as i64) - triples, src.len as i64, if_less[max_log, WINDOW[by]]];
    mut bits   = if_less[log - 1, HEADS[by]];
    mut chains = if_less[log, CHAINS[by]];
    if[rows_log > 0 && (src.len as i64) > SMALL_ROWS] { set chains = if_less[chains, rows_log]; };
    mut drop = FIVE_BYTES;
    if[by <= FAST_LEVEL] { set drop = SIX_BYTES; };
    if[by < FAST_LEVEL && (src.len as i64) > SEVENS_FROM] { set drop = SEVEN_BYTES; };
    mut small = SMALL;
    if[rows_log > 0] {
        set small = SMALL_VALUED;
        if[by == NEAR_LEVEL] { set small = SMALL_VALUED >> 1; };
    };
    if[(src.len as i64) <= small] { set drop = FOUR_BYTES; };
    mut chain_shift = 64 - chains;
    if[by > DOUBLE_LEVEL && !has_two[by]] {
        // one byte in head for each entry of chain, or two
        set bits        = chains - 2 + (has_sixths[by] as i64);
        set chain_shift = 64 - (chains - ROW[by] + TAG_BITS);
    };
    // rows are to begin where a cache line does; there is room to spare then
    mut first = triples;
    if[by > DOUBLE_LEVEL && !has_two[by]] {
        @unsafe {
            expr at   = bitcast[addr[work[triples]], i64];
            set first = triples + (((0 - at) & 63) >> 2);
        };
    };
    expr heads = first + (1 << bits);
    expr used  = heads + (1 << chains);
    over[i = first until used] { set work[i] = 0; };
    return Matcher[
        src = src,
        triples = work[0 until triples],
        head = work[first until heads],
        chain = work[heads until used],
        window_log = log,
        shift = (64 - bits) as u32,
        chain_shift = chain_shift as u32,
        drop = drop,
        max_distance = (1 << log) - reserve,
        max_len = max_len,
        level = by,
        depth = DEPTH[by],
        second = DEPTH[by],
        twice = false,
        nice = NICE[by],
        row_log = ROW[by],
        eager = eager,
        content = NICE[by],
        valued = false,
        next = 0,
    ];
}
