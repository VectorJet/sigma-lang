/*
 * std/comp/inflate — the decoder of DEFLATE's compressed blocks that both
 * forms of std::comp::deflate share: the one from slice to slice and the one
 * over std::io, whose output is a ring.
 *
 * A Table answers with one load for a code of up to `root` bits and with two
 * for a longer one. `run` decodes for as long as nothing it touches is near an
 * edge; `step` takes one symbol from whatever bits there are, and is the one
 * that finds out what is wrong with a stream.
 */

mode[functional];

use[std::comp::error];
use[peek64, poke64 from std::comp::wire];
use[raw_at from std::core::memory];

const LITERALS: i64  = 0; // symbols are literals, the end and lengths
const DISTANCES: i64 = 1;

const LITERAL_ROOT: i64  = 10;
const DISTANCE_ROOT: i64 = 8;
// More than any code of 288 symbols and 15 bits takes: 1334 if it is
// complete, and at most one subtable (32) beside that if it is not.
const CELLS: i64 = 2048;

/*
 * A cell: bits 0-7 how many bits the symbol takes, extra bits included, bits
 * 8-11 how many of those are the code, from bit 16 on the literal, or the
 * least length or distance.
 *   LITERAL   a literal
 *   OTHER     none of the rest; with it one of
 *   DEEPER      a longer code: bits 16-30 where its subtable is, bits 8-11
 *               how many bits pick a cell there
 *   LAST        the end of the block
 *   neither     no such code, or a symbol that means nothing
 */
const LITERAL: u32 = 0x80000000;
const OTHER: u32   = 0x8000;
const DEEPER: u32  = 0x4000;
const LAST: u32    = 0x2000;

// the least value and the extra bits of a length symbol from 257 on
expr LENGTH_BASE: array[i64, 29] = [
    3,
    4,
    5,
    6,
    7,
    8,
    9,
    10,
    11,
    13,
    15,
    17,
    19,
    23,
    27,
    31,
    35,
    43,
    51,
    59,
    67,
    83,
    99,
    115,
    131,
    163,
    195,
    227,
    258,
];
expr LENGTH_EXTRA: array[i64, 29] = [
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    1,
    1,
    1,
    1,
    2,
    2,
    2,
    2,
    3,
    3,
    3,
    3,
    4,
    4,
    4,
    4,
    5,
    5,
    5,
    5,
    0,
];

private func cell_of[kind: i64, symbol: i64, len: i64] return[u32] {
    expr code = ((len << 8) | len) as u32;
    if[kind == DISTANCES] {
        if[symbol >= 30] { return OTHER | code; };
        if[symbol < 4] { return code | (((symbol + 1) << 16) as u32); };
        expr extra = (symbol >> 1) - 1;
        expr base  = ((2 + (symbol & 1)) << extra) + 1;
        return (code + (extra as u32)) | ((base << 16) as u32);
    };
    if[symbol < 256] { return LITERAL | code | ((symbol << 16) as u32); };
    if[symbol == 256] { return OTHER | LAST | code; };
    if[symbol > 285] { return OTHER | code; };
    return (code + (LENGTH_EXTRA[symbol - 257] as u32)) | ((LENGTH_BASE[symbol - 257] << 16) as u32);
}

store Table {
    mut cells: array[u32, 2048];
    kind:      i64;
    root:      i64;

    // No codes at all: a block of literals has no use for distances.
    op clear[self: Table] {
        over[i = 0 until 1 << self.root] { set self.cells[i] = OTHER; };
    }

    // The canonical code with these lengths; 0 is a symbol that has none. An
    // incomplete code is accepted, one with too many codes or none is not.
    op build[self: Table, lengths: slice[u8]] return[i64!error::CompError] {
        mut counts: array[i64, 16];
        mut starts: array[i64, 17];
        mut sorted: array[u16, 288];
        over[i = 0 until 16] { set counts[i] = 0; };
        if[lengths.len > 288] { return Err[error::CompError.CorruptData]; };
        over[i = 0 until lengths.len] {
            if[lengths[i] > 15] { return Err[error::CompError.CorruptData]; };
            set counts[lengths[i] as i64] += 1;
        };
        set counts[0]    = 0;
        set starts[1]    = 0;
        mut longest: i64 = 0;
        mut left: i64    = 1;
        over[len = 1 until 16] {
            set starts[len + 1] = starts[len] + counts[len];
            set left            = (left << 1) - counts[len];
            if[left < 0] { return Err[error::CompError.CorruptData]; };
            if[counts[len] != 0] { set longest = len; };
        };
        expr total = starts[16];
        if[total == 0] { return Err[error::CompError.CorruptData]; };
        over[i = 0 until lengths.len] {
            expr len = lengths[i] as i64;
            if[len != 0] {
                set sorted[starts[len]] = i as u16;
                set starts[len] += 1;
            };
        };

        expr root      = self.root;
        expr root_size = 1 << root;
        // what no code leads to is known to be wrong after `longest` bits
        expr none = OTHER | (((longest << 8) | longest) as u32);
        if[left != 0] {
            over[i = 0 until root_size] { set self.cells[i] = none; };
        };
        mut used    = root_size;
        mut code    = 0;  // the next one, its first bit lowest as in the stream
        mut under   = -1; // the root cell of the subtable being filled
        mut sub_at  = 0;
        mut sub_len = 0;
        mut len     = 1;
        over[k = 0 until total] {
            limit[counts[len] == 0] { set len += 1; };
            expr cell = cell_of[self.kind, sorted[k] as i64, len];
            if[len <= root] {
                mut at = code;
                limit[at < root_size][at += 1 << len] { set self.cells[at] = cell; };
            } else {
                if[(code & (root_size - 1)) != under] {
                    set under   = code & (root_size - 1);
                    set sub_at  = used;
                    set sub_len = len - root;
                    // as many bits as it takes for all codes that begin so
                    mut room = (1 << sub_len) - counts[len];
                    limit[room > 0 && root + sub_len < longest] {
                        set sub_len += 1;
                        set room = (room << 1) - counts[root + sub_len];
                    };
                    set used += 1 << sub_len;
                    if[used > CELLS] { return Err[error::CompError.CorruptData]; };
                    if[left != 0] {
                        over[i = sub_at until used] { set self.cells[i] = none; };
                    };
                    set self.cells[under] = OTHER | DEEPER | (((sub_at << 16) | (sub_len << 8) | root) as u32);
                };
                mut at = code >> root;
                limit[at < (1 << sub_len)][at += 1 << (len - root)] { set self.cells[sub_at + at] = cell; };
            };
            set counts[len] -= 1;
            // one more, counted from the last bit of the code down
            mut bit = 1 << (len - 1);
            limit[(code & bit) != 0] { set bit = bit >> 1; };
            set code = (code & (bit - 1)) | bit;
            if[bit == 0] { set code = 0; };
        };
        return Ok[total];
    }

    // The cell of the code that `bits` begins with.
    op find[self: Table, bits: u64] return[u32] {
        expr cell = self.cells[(bits & (((1 << self.root) - 1) as u64)) as i64];
        if[(cell & DEEPER) == 0 || (cell & OTHER) == 0 || (cell & LITERAL) != 0] { return cell; };
        expr below = (1 << ((cell >> 8) & 15)) - 1;
        return self.cells[((cell >> 16) as i64) + (((bits >> (self.root as u64)) as i64) & (below as i64))];
    }
}

func literals_new[] return[Table] {
    return Table[kind = LITERALS, root = LITERAL_ROOT];
}

func distances_new[] return[Table] {
    return Table[kind = DISTANCES, root = DISTANCE_ROOT];
}

// what step found
const MORE: i64  = 0; // the bits end inside the symbol
const BAD: i64   = 1;
const END: i64   = 2;
const BYTE: i64  = 3;
const MATCH: i64 = 4;

store Step {
    mut taken:    i64; // bits
    mut value:    i64; // the literal, or the length of the match
    mut distance: i64;
}

func step_new[] return[Step] {
    return Step[taken = 0, value = 0, distance = 0];
}

// the 57 bits or more from bit_at on, zeros where src ends
func bits_from[src: slice[u8], bit_at: i64] return[u64] {
    expr n        = src.len as i64;
    expr at       = bit_at >> 3;
    mut word: u64 = 0;
    over[i = 0 until 8] {
        if[at + i < n] { set word = word | ((src[at + i] as u64) << ((i * 8) as u64)); };
    };
    return word >> ((bit_at & 7) as u64);
}

// extra bits of a cell whose symbol is what `bits` begins with
private func value_of[cell: u32, bits: u64] return[i64] {
    expr all  = (cell & 255) as u64;
    expr code = ((cell >> 8) & 15) as u64;
    return ((cell >> 16) as i64) + (((bits & ((1 << all) - 1)) >> code) as i64);
}

// The one symbol at the front of `bits`, `there` of which are the stream's.
func step[literals: Table, distances: Table, bits: u64, there: i64, s: Step] return[i64] {
    expr cell = literals.find[bits];
    expr n    = (cell & 255) as i64;
    if[n > there] { return MORE; };
    set s.taken = n;
    if[(cell & LITERAL) != 0] {
        set s.value = ((cell >> 16) & 255) as i64;
        return BYTE;
    };
    if[(cell & OTHER) != 0] {
        if[(cell & LAST) != 0] { return END; };
        return BAD;
    };
    set s.value = value_of[cell, bits];
    expr rest   = bits >> (n as u64);
    expr far    = distances.find[rest];
    set s.taken = n + ((far & 255) as i64);
    if[s.taken > there] { return MORE; };
    if[(far & OTHER) != 0] { return BAD; };
    set s.distance = value_of[far, rest];
    return MATCH;
}

store Cursor {
    mut bit_at: i64; // in src
    mut out_at: i64; // in dst
}

func cursor_new[bit_at: i64, out_at: i64] return[Cursor] {
    return Cursor[bit_at = bit_at, out_at = out_at];
}

/*
 * Decode for as long as src and dst have room to spare. True: the block has
 * ended. False: it stopped before a symbol that is for step.
 *
 * lap: dst is a ring that has been filled before, so that a distance may lead
 * back past its start to its end. `window` is the farthest a distance may go,
 * no more than dst is long.
 *
 * Nothing is called in here and everything is an address, so that all of it
 * stays in registers. What the raw loads and stores rest on:
 *   - in <= in_limit at the top of the loop: two refills of a word each, the
 *     first of which moves `in` by 7 at most, stay in src;
 *   - out <= out_limit at the top: 3 literals, a match of 258 and the word
 *     after it, which is put back, stay in dst;
 *   - a refill leaves 56 bits or more. Three literals from the root table take
 *     30 at most; a length and its distance take 20 + 28;
 *   - every index into a table is within it, see Table.build;
 *   - a match does not begin before dst, nor end behind it.
 */
func run[
    literals: Table,
    distances: Table,
    src: slice[u8],
    dst: mut slice[u8],
    c: Cursor,
    window: i64,
    lap: bool,
] return[bool] {
    expr first = c.bit_at >> 3;
    expr size  = dst.len as i64;
    if[first < 0 || first > (src.len as i64) - 16 || c.out_at < 0 || c.out_at > size - 272 || window > size] {
        return false;
    };
    @unsafe {
        expr src_at    = bitcast[addr[src[0]], i64];
        expr dst_at    = bitcast[addr[dst[0]], i64];
        expr lit_at    = bitcast[addr[literals.cells[0]], i64];
        expr far_at    = bitcast[addr[distances.cells[0]], i64];
        expr in_limit  = src_at +% (src.len as i64) -% 16;
        expr out_limit = dst_at +% size -% 272;
        mut in_at      = src_at +% first;
        mut out        = dst_at +% c.out_at;
        expr skip      = (c.bit_at & 7) as u64;
        // `count` bits of buf are taken into account; there may be more above
        // them, and those are what the next refill puts there
        mut buf   = peek64[in_at] >> skip;
        mut count = 56 -% skip;
        set in_at = in_at +% 7;
        mut ended = false;
        limit[in_at <= in_limit && out <= out_limit] {
            set buf   = buf | (peek64[in_at] << count);
            set in_at = in_at +% (((63 -% count) >> 3) as i64);
            set count = count | 56;
            mut cell  = deref[raw_at[lit_at +% (((buf & 1023) << 2) as[truncate, i64])], u32];
            if[(cell & LITERAL) != 0] {
                set deref[raw_at[out], u8] = ((cell >> 16) & 255) as u8;
                set out                    = out +% 1;
                set buf                    = buf >> ((cell & 15) as u64);
                set count                  = count -% ((cell & 15) as u64);
                set cell                   = deref[raw_at[lit_at +% (((buf & 1023) << 2) as[truncate, i64])], u32];
                if[(cell & LITERAL) != 0] {
                    set deref[raw_at[out], u8] = ((cell >> 16) & 255) as u8;
                    set out                    = out +% 1;
                    set buf                    = buf >> ((cell & 15) as u64);
                    set count                  = count -% ((cell & 15) as u64);
                    set cell                   = deref[raw_at[lit_at +% (((buf & 1023) << 2) as[truncate, i64])], u32];
                    if[(cell & LITERAL) != 0] {
                        set deref[raw_at[out], u8] = ((cell >> 16) & 255) as u8;
                        set out                    = out +% 1;
                        set buf                    = buf >> ((cell & 15) as u64);
                        set count                  = count -% ((cell & 15) as u64);
                        continue;
                    };
                };
                set buf   = buf | (peek64[in_at] << count);
                set in_at = in_at +% (((63 -% count) >> 3) as i64);
                set count = count | 56;
            };
            if[(cell & OTHER) != 0] {
                if[(cell & DEEPER) != 0] {
                    expr below = (1 << ((cell >> 8) & 15)) -% 1;
                    set cell = deref[
                        raw_at[lit_at +% ((((cell >> 16) as u64) +% ((buf >> 10) & (below as[
                            truncate,
                            u64,
                        ]))) << 2) as[truncate, i64]],
                        u32,
                    ];
                };
                if[(cell & LITERAL) != 0] {
                    set deref[raw_at[out], u8] = ((cell >> 16) & 255) as u8;
                    set out                    = out +% 1;
                    set buf                    = buf >> ((cell & 15) as u64);
                    set count                  = count -% ((cell & 15) as u64);
                    continue;
                };
                if[(cell & OTHER) != 0] {
                    if[(cell & LAST) != 0] {
                        set count = count -% ((cell & 15) as u64);
                        set ended = true;
                    };
                    break;
                };
            };
            // a match; until it is known to be good, buf and count stay
            expr n = (cell & 31) as u64;
            expr length = ((cell >> 16) as i64) +%
                (((buf & ((1 << n) -% 1)) >> (((cell >> 8) & 15) as u64)) as[truncate, i64]);
            expr rest = buf >> n;
            mut far   = deref[raw_at[far_at +% (((rest & 255) << 2) as[truncate, i64])], u32];
            if[(far & OTHER) != 0] {
                if[(far & DEEPER) == 0] { break; };
                expr below = (1 << ((far >> 8) & 15)) -% 1;
                set far = deref[
                    raw_at[far_at +% ((((far >> 16) as u64) +% ((rest >> 8) & (below as[
                        truncate,
                        u64,
                    ]))) << 2) as[truncate, i64]],
                    u32,
                ];
                if[(far & OTHER) != 0] { break; };
            };
            expr m = (far & 31) as u64;
            expr distance = ((far >> 16) as i64) +%
                (((rest & ((1 << m) -% 1)) >> (((far >> 8) & 15) as u64)) as[truncate, i64]);
            if[distance > window] { break; };
            mut of_at = out -% distance;
            expr end  = out +% length;
            if[of_at < dst_at] {
                if[!lap] { break; };
                set of_at = of_at +% size;
                if[of_at +% length +% 8 > dst_at +% size] { break; };
            };
            set buf   = rest >> m;
            set count = count -% n -% m;
            // whole words, and then the one behind the match as it was: in a
            // ring those are the oldest bytes, not free ones
            expr after = peek64[end];
            if[distance >= 8] {
                poke64[out, peek64[of_at]];
                set out = out +% 8;
                limit[out < end] {
                    set of_at = of_at +% 8;
                    poke64[out, peek64[of_at]];
                    set out = out +% 8;
                };
            } else {
                // each word has `distance` right bytes at its front
                limit[out < end] {
                    poke64[out, peek64[of_at]];
                    set of_at = of_at +% distance;
                    set out   = out +% distance;
                };
            };
            poke64[end, after];
            set out = end;
        };
        set c.bit_at = ((in_at -% src_at) << 3) -% (count as[truncate, i64]);
        set c.out_at = out -% dst_at;
        return ended;
    };
}
