/*
 * std/comp/zstd/fse — finite state entropy: the tables, how they are written
 * in a frame (RFC 8878 §4.1), and the bit reader that runs backwards.
 */

mode[functional];

use[std::comp::bitsink];
use[std::comp::error];
use[LARGEST_THREE, LARGE_THREE from std::comp::matcher];
use[std::comp::zstd];
use[if_less, load64 from std::comp::wire];
use[std::core::integers];
use[raw_at from std::core::memory];

const LITERAL_CODES: i64 = 36;
const MATCH_CODES: i64   = 53;
const OFFSET_CODES: i64  = 32;

const LITERAL_LOG: i64 = 9;
const MATCH_LOG: i64   = 9;
const OFFSET_LOG: i64  = 8;

// what the encoder's matcher does at each level
expr SEARCH: array[i64, 10] = [1, 1, 2, LARGE_THREE, LARGEST_THREE, 5, 6, 6, 6, 6];
// and how many entries its rows have, see matcher_new
expr ROWS: array[i64, 10] = [0, 0, 0, 0, 0, 18, 19, 19, 19, 19];

// the first length each code stands for, and how many bits are added to it
expr LITERAL_BASE: array[
    u32,
    36,
] = [
    0,
    1,
    2,
    3,
    4,
    5,
    6,
    7,
    8,
    9,
    10,
    11,
    12,
    13,
    14,
    15,
    16,
    18,
    20,
    22,
    24,
    28,
    32,
    40,
    48,
    64,
    128,
    256,
    512,
    1024,
    2048,
    4096,
    8192,
    16384,
    32768,
    65536,
];
expr LITERAL_BITS: array[
    u8,
    36,
] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 3, 3, 4, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16];
expr MATCH_BASE: array[
    u32,
    53,
] = [
    3,
    4,
    5,
    6,
    7,
    8,
    9,
    10,
    11,
    12,
    13,
    14,
    15,
    16,
    17,
    18,
    19,
    20,
    21,
    22,
    23,
    24,
    25,
    26,
    27,
    28,
    29,
    30,
    31,
    32,
    33,
    34,
    35,
    37,
    39,
    41,
    43,
    47,
    51,
    59,
    67,
    83,
    99,
    131,
    259,
    515,
    1027,
    2051,
    4099,
    8195,
    16387,
    32771,
    65539,
];
expr MATCH_BITS: array[
    u8,
    53,
] = [
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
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
    3,
    3,
    4,
    4,
    5,
    7,
    8,
    9,
    10,
    11,
    12,
    13,
    14,
    15,
    16,
];

// the distributions a block may use without sending them; -1 is "less than 1"
expr LITERAL_DEFAULT: array[
    i16,
    36,
] = [4, 3, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1, 1, 1, 2, 2, 2, 2, 2, 2, 2, 2, 2, 3, 2, 1, 1, 1, 1, 1, -1, -1, -1, -1];
expr MATCH_DEFAULT: array[
    i16,
    53,
] = [
    1,
    4,
    3,
    2,
    2,
    2,
    2,
    2,
    2,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    1,
    -1,
    -1,
    -1,
    -1,
    -1,
    -1,
    -1,
];
expr OFFSET_DEFAULT: array[
    i16,
    29,
] = [1, 1, 1, 1, 1, 1, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, -1, -1, -1, -1, -1];
const LITERAL_DEFAULT_LOG: i64 = 6;
const MATCH_DEFAULT_LOG: i64   = 6;
const OFFSET_DEFAULT_LOG: i64  = 5;

internal func high_bit[v: i64] return[i64] {
    return 63 - integers::clz[v as u64];
}

// ---- reading backwards --------------------------------------------------------

// The bits of s below bit `bit_at`, the next one to read at the top of the
// word. At least 57 are good (fewer only at the start of s, zeros after them).
internal func bits_below[s: slice[u8], bit_at: i64] return[u64] {
    expr end = (bit_at +% 7) >> 3;
    if[end < 8] { return first_bits[s, bit_at]; };
    return load64[s, end -% 8] << ((end *% 8 -% bit_at) as[truncate, u64]);
}

private func first_bits[s: slice[u8], bit_at: i64] return[u64] {
    if[bit_at <= 0] { return 0; };
    mut w: u64 = 0;
    over[k = 0 until (bit_at + 7) >> 3] {
        set w = w | ((s[k] as u64) << ((k * 8) as u64));
    };
    return w << ((64 - bit_at) as u64);
}

// the top n bits of a word, 0 <= n <= 32
internal func top[w: u64, n: i64] return[i64] {
    return ((w >> 1) >> ((63 -% n) as[truncate, u64])) as i64;
}

// Where the bits of a backward stream end: just below the highest set bit of
// its last byte. -1: there is no such bit, so it is not a stream.
internal func stream_end[s: slice[u8]] return[i64] {
    expr n = s.len as i64;
    if[n == 0] { return 0 - 1; };
    expr last = s[n - 1] as i64;
    if[last == 0] { return 0 - 1; };
    return (n - 1) * 8 + high_bit[last];
}

// ---- decoding tables ----------------------------------------------------------

/*
 * One state per cell, packed so that a step is one load:
 *   bits 0-31 the value (a symbol, or the first length or offset of a code),
 *   32-39 the bits to add to it, 40-47 the bits of the next state, 48-63 what
 *   those are added to.
 *
 * In a table that is ready, no state leads out of it: `build` makes sure of
 * 1 <= x < 2^(log+1) for each cell, so with bits = log - high_bit[x] what it
 * adds to is (x << bits) - 2^log, from 0 to 2^log - 2^bits, and `bits` bits
 * more stay below 2^log. The decoder's fast loop rests on that.
 */
store FseTable {
    mut cell:  array[u64, 512];
    mut log:   i64;
    mut ready: bool;

    // every state gives the one symbol
    op set_single[self: FseTable, value: u64, extra: u64] {
        set self.cell[0] = value | (extra << 32);
        set self.log     = 0;
        set self.ready   = true;
    }

    /*
     * Counts sum to 2^log, each -1 counting as 1. Symbol s stands for
     * values[s] and extra[s] more bits.
     */
    op build[self: FseTable, counts: slice[i16], log: i64, values: slice[u32], extra: slice[u8]] return[bool] {
        expr kinds = counts.len as i64;
        if[log < 5 || log > 9 || kinds > SYMBOLS || values.len < counts.len || extra.len < counts.len] { return false; };
        set self.ready = false;
        mut next: array[u32, 64];   // SYMBOLS
        mut facts: array[u64, 64];  // SYMBOLS
        mut spread: array[u8, 512]; // the symbol of each state
        expr states  = 1 << log;
        expr mask    = states - 1;
        mut high     = states - 1;
        mut sum: i64 = 0;
        over[s = 0 until kinds] {
            expr count   = counts[s] as i64;
            set facts[s] = (values[s] as u64) | ((extra[s] as u64) << 32);
            if[count < 0] {
                if[high < 0] { return false; };
                set spread[high] = s as u8;
                set high -= 1;
                set next[s] = 1;
                set sum += 1;
            } else {
                set next[s] = count as u32;
                set sum += count;
            };
        };
        if[sum != states] { return false; };
        expr stride = (states >> 1) + (states >> 3) + 3;
        /*
         * `at` is masked to the table, and a symbol below SYMBOLS. As the
         * counts add up to the states, the walk ends after one round and a
         * symbol's next is below 2 * states, and is not 0 for one that has a
         * state.
         */
        @unsafe {
            expr spread_at = bitcast[addr[spread[0]], i64];
            expr next_at   = bitcast[addr[next[0]], i64];
            expr facts_at  = bitcast[addr[facts[0]], i64];
            expr cells     = bitcast[addr[self.cell[0]], i64];
            mut at: i64    = 0;
            over[s = 0 until kinds] {
                mut k = counts[s] as i64;
                limit[k > 0] {
                    set deref[raw_at[spread_at +% at], u8] = (s & 255) as u8;
                    set at                                 = (at +% stride) & mask;
                    limit[at > high] { set at = (at +% stride) & mask; };
                    set k = k -% 1;
                };
            };
            if[at != 0] { return false; };
            mut u: i64 = 0;
            limit[u < states] {
                expr s               = deref[raw_at[spread_at +% u], u8] as i64;
                expr mine            = raw_at[next_at +% (s << 2)];
                expr x               = deref[mine, u32] as u64;
                set deref[mine, u32] = ((x +% 1) & 0xffffffff) as u32;
                expr bits            = (log -% high_bit[x as[truncate, i64]]) as u64;
                expr to              = (x << (bits & 63)) -% (states as[truncate, u64]);
                set deref[
                    raw_at[cells +% (u << 3)],
                    u64,
                ] = deref[raw_at[facts_at +% (s << 3)], u64] | (bits << 40) | (to << 48);
                set u = u +% 1;
            };
        };
        set self.log   = log;
        set self.ready = true;
        return true;
    }
}

private const SYMBOLS: i64 = 64; // no table has more

func fse_table_new[] return[FseTable] {
    return FseTable[log = 0, ready = false];
}

// a distribution read from a block
store FseCounts {
    mut count: array[i16, 256];
    mut len:   i64; // symbols listed
    mut log:   i64;
    mut used:  i64; // bytes read

    op read[self: FseCounts, src: slice[u8], max_symbols: i64, max_log: i64] return[bool!error::CompError] {
        mut bit_at: i64 = 4;
        if[src.len == 0] { return Err[error::CompError.Truncated]; };
        expr log = (src[0] & 15) as i64 + 5;
        if[log > max_log] { return Err[error::CompError.CorruptData]; };
        mut left      = (1 << log) + 1;
        mut threshold = 1 << log;
        mut bits      = log + 1;
        mut s: i64    = 0;
        mut zero_run  = false;
        limit[left > 1 && s < max_symbols] {
            if[zero_run] {
                mut more = true;
                limit[more && s < max_symbols] {
                    expr run = (bits_at[src, bit_at] & 3) as i64;
                    set bit_at += 2;
                    over[k = 0 until run] {
                        if[s >= max_symbols] { return Err[error::CompError.CorruptData]; };
                        set self.count[s] = 0;
                        set s += 1;
                    };
                    set more = run == 3;
                };
                if[s >= max_symbols] { return Err[error::CompError.CorruptData]; };
            };
            // values under `spare` take one bit less
            expr spare = 2 * threshold - 1 - left;
            expr v     = (bits_at[src, bit_at] as i64) & (2 * threshold - 1);
            mut value  = v & (threshold - 1);
            if[value < spare] {
                set bit_at += bits - 1;
            } else {
                set value = v;
                if[value >= threshold] { set value -= spare; };
                set bit_at += bits;
            };
            set value -= 1;
            if[value < 0] { set left -= 1; } else { set left -= value; };
            set self.count[s] = value as i16;
            set s += 1;
            set zero_run = value == 0;
            limit[left < threshold] {
                set bits -= 1;
                set threshold = threshold >> 1;
            };
            if[bit_at > (src.len as i64) * 8] { return Err[error::CompError.Truncated]; };
        };
        if[left != 1] { return Err[error::CompError.CorruptData]; };
        set self.len  = s;
        set self.log  = log;
        set self.used = (bit_at + 7) >> 3;
        return Ok[true];
    }
}

func fse_counts_new[] return[FseCounts] {
    return FseCounts[len = 0, log = 0, used = 0];
}

// 32 bits from bit `at` on, forwards; zeros past the end
private func bits_at[s: slice[u8], at: i64] return[u64] {
    expr first = at >> 3;
    if[first + 8 <= (s.len as i64)] { return (load64[s, first] >> ((at & 7) as u64)) & 0xffffffff; };
    mut w: u64 = 0;
    over[k = 0 until 5] {
        if[first + k < (s.len as i64)] {
            set w = w | ((s[first + k] as u64) << ((k * 8) as u64));
        };
    };
    return (w >> ((at & 7) as u64)) & 0xffffffff;
}

// ---- encoding -----------------------------------------------------------------

// the codes by length, for literal runs under 64 ...
expr LITERAL_WORD: array[
    u32,
    64,
] = [
    0x0,
    0x1000000,
    0x2000000,
    0x3000000,
    0x4000000,
    0x5000000,
    0x6000000,
    0x7000000,
    0x8000000,
    0x9000000,
    0xa000000,
    0xb000000,
    0xc000000,
    0xd000000,
    0xe000000,
    0xf000000,
    0x10010000,
    0x10010001,
    0x11010000,
    0x11010001,
    0x12010000,
    0x12010001,
    0x13010000,
    0x13010001,
    0x14020000,
    0x14020001,
    0x14020002,
    0x14020003,
    0x15020000,
    0x15020001,
    0x15020002,
    0x15020003,
    0x16030000,
    0x16030001,
    0x16030002,
    0x16030003,
    0x16030004,
    0x16030005,
    0x16030006,
    0x16030007,
    0x17030000,
    0x17030001,
    0x17030002,
    0x17030003,
    0x17030004,
    0x17030005,
    0x17030006,
    0x17030007,
    0x18040000,
    0x18040001,
    0x18040002,
    0x18040003,
    0x18040004,
    0x18040005,
    0x18040006,
    0x18040007,
    0x18040008,
    0x18040009,
    0x1804000a,
    0x1804000b,
    0x1804000c,
    0x1804000d,
    0x1804000e,
    0x1804000f,
];
// ... and by length less 3, for matches under 131
expr MATCH_WORD: array[
    u32,
    128,
] = [
    0x0,
    0x1000000,
    0x2000000,
    0x3000000,
    0x4000000,
    0x5000000,
    0x6000000,
    0x7000000,
    0x8000000,
    0x9000000,
    0xa000000,
    0xb000000,
    0xc000000,
    0xd000000,
    0xe000000,
    0xf000000,
    0x10000000,
    0x11000000,
    0x12000000,
    0x13000000,
    0x14000000,
    0x15000000,
    0x16000000,
    0x17000000,
    0x18000000,
    0x19000000,
    0x1a000000,
    0x1b000000,
    0x1c000000,
    0x1d000000,
    0x1e000000,
    0x1f000000,
    0x20010000,
    0x20010001,
    0x21010000,
    0x21010001,
    0x22010000,
    0x22010001,
    0x23010000,
    0x23010001,
    0x24020000,
    0x24020001,
    0x24020002,
    0x24020003,
    0x25020000,
    0x25020001,
    0x25020002,
    0x25020003,
    0x26030000,
    0x26030001,
    0x26030002,
    0x26030003,
    0x26030004,
    0x26030005,
    0x26030006,
    0x26030007,
    0x27030000,
    0x27030001,
    0x27030002,
    0x27030003,
    0x27030004,
    0x27030005,
    0x27030006,
    0x27030007,
    0x28040000,
    0x28040001,
    0x28040002,
    0x28040003,
    0x28040004,
    0x28040005,
    0x28040006,
    0x28040007,
    0x28040008,
    0x28040009,
    0x2804000a,
    0x2804000b,
    0x2804000c,
    0x2804000d,
    0x2804000e,
    0x2804000f,
    0x29040000,
    0x29040001,
    0x29040002,
    0x29040003,
    0x29040004,
    0x29040005,
    0x29040006,
    0x29040007,
    0x29040008,
    0x29040009,
    0x2904000a,
    0x2904000b,
    0x2904000c,
    0x2904000d,
    0x2904000e,
    0x2904000f,
    0x2a050000,
    0x2a050001,
    0x2a050002,
    0x2a050003,
    0x2a050004,
    0x2a050005,
    0x2a050006,
    0x2a050007,
    0x2a050008,
    0x2a050009,
    0x2a05000a,
    0x2a05000b,
    0x2a05000c,
    0x2a05000d,
    0x2a05000e,
    0x2a05000f,
    0x2a050010,
    0x2a050011,
    0x2a050012,
    0x2a050013,
    0x2a050014,
    0x2a050015,
    0x2a050016,
    0x2a050017,
    0x2a050018,
    0x2a050019,
    0x2a05001a,
    0x2a05001b,
    0x2a05001c,
    0x2a05001d,
    0x2a05001e,
    0x2a05001f,
];

store FseEncoder {
    mut states: array[u16, 512];
    mut bits:   array[i64, 64]; // per symbol: (bits << 16) - the first state that takes them
    mut find:   array[i64, 64]; // per symbol: where its states begin
    mut log:    i64;

    /*
     * The table for these counts, 64 at most, which add up to 2^log, 512 at
     * most, a -1 being for one state at the end. That sum is looked at before
     * the raw loads and stores, and keeps them where they belong: `at` is
     * masked, `high` goes down once for each -1, and the states of a symbol
     * lie side by side from its start on, 2^log together.
     */
    op build[self: FseEncoder, counts: slice[i16], log: i64] {
        mut cells: array[u64, 64]; // a byte for each state, in words as they are cleared one by one
        mut starts: array[i64, 65];
        expr n = counts.len as i64;
        if[log < 5 || log > 9 || n > 64] { halt; };
        expr states  = 1 << log;
        expr mask    = states - 1;
        mut high     = mask;
        mut sum: i64 = 0;
        over[s = 0 until n] {
            mut c = counts[s] as i64;
            if[c == -1] {
                set c = 1;
                set cells[high >> 3] |= (s as u64) << (((high & 7) * 8) as u64);
                set high -= 1;
            };
            if[c < 0] { halt; };
            set starts[s] = sum;
            set sum += c;
            if[c == 1] {
                set self.bits[s] = (log << 16) - states;
            } elif[c > 1] {
                expr most        = log - high_bit[c - 1];
                set self.bits[s] = (most << 16) - (c << most);
            };
            set self.find[s] = starts[s] - c;
        };
        if[sum != states] { halt; };
        @unsafe {
            expr cell_at   = bitcast[addr[cells[0]], i64];
            expr start_at  = bitcast[addr[starts[0]], i64];
            expr states_at = bitcast[addr[self.states[0]], i64];
            expr stride    = (states >> 1) +% (states >> 3) +% 3;
            mut at: i64    = 0;
            over[s = 0 until n] {
                mut left = counts[s] as i64;
                // seldom is any place at the end taken already
                limit[left > 0 && high == mask] {
                    set deref[raw_at[cell_at +% at], u8] = (s & 255) as u8;
                    set at                               = (at +% stride) & mask;
                    set left                             = left -% 1;
                };
                limit[left > 0] {
                    set deref[raw_at[cell_at +% at], u8] = (s & 255) as u8;
                    set at                               = (at +% stride) & mask;
                    limit[at > high] { set at = (at +% stride) & mask; };
                    set left = left -% 1;
                };
            };
            mut u: i64 = 0;
            limit[u < states] {
                expr slot                                         = raw_at[start_at +% ((deref[raw_at[cell_at +% u], u8] as i64) << 3)];
                expr place                                        = deref[slot, i64];
                set deref[slot, i64]                              = place +% 1;
                set deref[raw_at[states_at +% (place << 1)], u16] = ((states +% u) & 65535) as u16;
                set u                                             = u +% 1;
            };
        };
        set self.log = log;
    }

    // the one symbol there is: no bits, no states
    op set_single[self: FseEncoder, s: i64] {
        set self.log       = 0;
        set self.bits[s]   = 0 - 1;
        set self.find[s]   = 0 - 1;
        set self.states[0] = 1;
    }

    // a state that decodes to s, costing nothing
    op first[self: FseEncoder, s: i64] return[i64] {
        expr n = (self.bits[s] + 32768) >> 16;
        return self.states[(((n << 16) - self.bits[s]) >> n) + self.find[s]] as i64;
    }

    // how many low bits of `state` lead there from a state for s ...
    op bits_out[self: FseEncoder, state: i64, s: i64] return[i64] {
        return (state + self.bits[s]) >> 16;
    }

    // ... and that state, given how many
    op former[self: FseEncoder, state: i64, n: i64, s: i64] return[i64] {
        return self.states[(state >> n) + self.find[s]] as i64;
    }

    // write those bits; returns the former state
    op step_back[self: FseEncoder, sink: bitsink::BitSink, state: i64, s: i64] return[i64] {
        expr n = self.bits_out[state, s];
        sink.put[(state & ((1 << n) - 1)) as u64, n];
        return self.former[state, n, s];
    }

    // the state the decoder begins with
    op finish[self: FseEncoder, sink: bitsink::BitSink, state: i64] {
        sink.put[(state & ((1 << self.log) - 1)) as u64, self.log];
    }
}

func fse_encoder_new[] return[FseEncoder] {
    return FseEncoder[log = 0];
}

// how fine a table is worth sending for `total` symbols of `n` kinds
internal func table_log[total: i64, n: i64, max_log: i64] return[i64] {
    mut log = if_less[high_bit[total] - 1, max_log];
    if[log < 5] { set log = 5; };
    limit[(1 << log) < n && log < max_log] { set log += 1; };
    return log;
}

// Scale freqs so they sum to 2^log and every symbol that occurs keeps a state.
internal func normalize[freqs: slice[u32], total: i64, log: i64, out: mut slice[i16]] {
    expr states  = 1 << log;
    mut sum: i64 = 0;
    // one division for all, with 40 bits after the point
    expr each = (states << 40) / total;
    over[s = 0 until freqs.len as i64] {
        mut c: i64 = 0;
        if[freqs[s] != 0] {
            set c = ((freqs[s] as i64) * each + (1 << 39)) >> 40;
            if[c == 0] { set c = 1; };
        };
        set out[s] = c as i16;
        set sum += c;
    };
    // what rounding got wrong goes to the most frequent, where it costs least
    limit[sum != states] {
        mut most: i64 = 0;
        over[s = 1 until freqs.len as i64] {
            if[out[s] > out[most]] { set most = s; };
        };
        if[sum < states] {
            set out[most] = ((out[most] as i64) + states - sum) as i16;
            return;
        };
        set out[most] -= 1;
        set sum -= 1;
    };
}

internal func write_counts[sink: bitsink::BitSink, counts: slice[i16], log: i64] {
    sink.put[(log - 5) as u64, 4];
    mut left      = (1 << log) + 1;
    mut threshold = 1 << log;
    mut bits      = log + 1;
    mut s: i64    = 0;
    mut zero_run  = false;
    expr n        = counts.len as i64;
    limit[s < n && left > 1] {
        if[zero_run] {
            mut run: i64 = 0;
            limit[counts[s] == 0] {
                set s += 1;
                set run += 1;
            };
            limit[run >= 3] {
                sink.put[3, 2];
                set run -= 3;
            };
            sink.put[run as u64, 2];
        };
        expr c = counts[s] as i64;
        set s += 1;
        expr spare = 2 * threshold - 1 - left;
        if[c < 0] { set left -= 1; } else { set left -= c; };
        mut v = c + 1;
        if[v >= threshold] { set v += spare; };
        if[v < spare] { sink.put[v as u64, bits - 1]; } else { sink.put[v as u64, bits]; };
        set zero_run = c == 0;
        limit[left < threshold] {
            set bits -= 1;
            set threshold = threshold >> 1;
        };
    };
    sink.align[];
}
