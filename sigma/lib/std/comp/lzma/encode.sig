/*
 * std/comp/lzma/encode — the LZMA encoder: a range coder driven by the
 * triples std::comp::matcher finds. Used for .lzma files here and for the
 * chunks of LZMA2 by std::comp::xz.
 */

mode[functional];

use[std::comp::error];
use[std::comp::lzma];
use[std::comp::matcher];
use[if_less, store32, store64 from std::comp::wire];
use[std::core::integers];
use[tree_log, tree_work from std::comp::tree];

const MAX_WINDOW_LOG: i64 = 26;
const MIN_WORK: i64       = 16384;

// The matcher's level by ours. Coding the symbols takes most of the time, so
// that a search that leaves fewer of them soon pays for itself.
private const FIRST_WEIGHED: i64 = 4; // the first level with the parser
// for the parser: how far matches are followed, and how many are looked at
private expr NICE: array[i64, 10]  = [0, 0, 0, 0, 16, 32, 64, 64, 64, 64];
private expr DEPTH: array[i64, 10] = [0, 0, 0, 0, 22, 20, 24, 24, 24, 24];
// in 16ths of a bit, see the parser
private expr SURE: array[i64, 10] = [0, 0, 0, 0, 0, 15, 16, 16, 16, 16];
private expr SEARCH: array[
    i64,
    10,
] = [
    6,
    6,
    8,
    matcher::SLOW_NINE,
    matcher::SLOW_NINE,
    matcher::SLOW_NINE,
    matcher::SLOW_NINE,
    matcher::SLOW_NINE,
    matcher::SLOW_NINE,
    matcher::SLOW_NINE,
];

// lc 3, lp 0, pb 2: what everyone uses
const LC: i64        = 3;
const PB: i64        = 2;
const PROPERTIES: u8 = 93;

// The work that lets compress look back over all of n bytes (at most 64 MiB).
// Anything from MIN_WORK up will do; less of it means a shorter window.
func work_len[n: i64] return[i64] {
    return matcher::MIN_MATCHER_WORK + PARSER_WORK + tree_work[n, MAX_WINDOW_LOG];
}

store Encoder {
    src:           slice[u8];
    dst:           mut slice[u8];
    mut at:        i64; // the next byte of dst
    mut full:      bool;
    mut low:       u64; // 33 bits: a carry may still ripple out
    mut range:     u32;
    mut held:      u8;  // the byte that carry would change ...
    mut held_ones: i64; // ... and it with the 0xff bytes after it
    mut state:     i64;
    mut rep0:      i64;
    mut rep1:      i64;
    mut rep2:      i64;
    mut rep3:      i64;
    mut prob:      array[u16, 14148];

    op reset[self: Encoder] {
        over[k = 0 until MODEL_SIZE] { set self.prob[k] = HALF; };
        set self.state = 0;
        set self.rep0  = 1;
        set self.rep1  = 1;
        set self.rep2  = 1;
        set self.rep3  = 1;
    }

    // begin a run of coded data at dst[at..]
    op open[self: Encoder, at: i64] {
        set self.at        = at;
        set self.full      = false;
        set self.low       = 0;
        set self.range     = 4294967295;
        set self.held      = 0;
        set self.held_ones = 1;
    }

    private op byte_out[self: Encoder, b: u8] {
        if[self.at >= (self.dst.len as i64)] {
            set self.full = true;
            return;
        };
        set self.dst[self.at] = b;
        set self.at += 1;
    }

    private op shift_low[self: Encoder] {
        if[self.low < 0xff000000 || self.low > 0xffffffff] {
            expr carry = (self.low >> 32) as u8;
            self.byte_out[self.held +% carry];
            over[k = 1 until self.held_ones] { self.byte_out[0xff +% carry]; };
            set self.held_ones = 0;
            set self.held      = ((self.low >> 24) & 255) as u8;
        };
        set self.held_ones += 1;
        set self.low = (self.low & 0x00ffffff) << 8;
    }

    // Write out what decides the last symbol; returns where the data ends.
    op close[self: Encoder] return[i64] {
        over[k = 0 until 5] { self.shift_low[]; };
        return self.at;
    }

    // how long the coded data would be if it were closed now
    op pending[self: Encoder, start: i64] return[i64] {
        return self.at - start + self.held_ones + 4;
    }

    private op bit[self: Encoder, which: i64, b: i64] {
        expr p     = self.prob[which] as u32;
        expr bound = (self.range >> PROB_BITS) *% p;
        if[b == 0] {
            set self.range       = bound;
            set self.prob[which] = (p +% ((PROB_ONE -% p) >> LEARN)) as u16;
        } else {
            set self.low         = self.low +% (bound as u64);
            set self.range       = self.range -% bound;
            set self.prob[which] = (p -% (p >> LEARN)) as u16;
        };
        if[self.range < RANGE_LOW] {
            set self.range = self.range << 8;
            self.shift_low[];
        };
    }

    private op tree[self: Encoder, base_at: i64, n: i64, v: i64] {
        mut m: i64 = 1;
        mut k      = n - 1;
        limit[k >= 0] {
            expr b = (v >> k) & 1;
            self.bit[base_at + m, b];
            set m = (m << 1) | b;
            set k -= 1;
        };
    }

    private op tree_reversed[self: Encoder, base_at: i64, n: i64, v: i64] {
        mut m: i64 = 1;
        over[k = 0 until n] {
            expr b = (v >> k) & 1;
            self.bit[base_at + m, b];
            set m = (m << 1) | b;
        };
    }

    private op even_bits[self: Encoder, n: i64, v: i64] {
        mut k = n - 1;
        limit[k >= 0] {
            set self.range = self.range >> 1;
            if[((v >> k) & 1) != 0] { set self.low = self.low +% (self.range as u64); };
            if[self.range < RANGE_LOW] {
                set self.range = self.range << 8;
                self.shift_low[];
            };
            set k -= 1;
        };
    }

    private op match_length[self: Encoder, base_at: i64, position: i64, length: i64] {
        expr v = length - MIN_MATCH;
        if[v < 8] {
            self.bit[base_at, 0];
            self.tree[base_at + LENGTH_LOW + position * 8, 3, v];
            return;
        };
        self.bit[base_at, 1];
        if[v < 16] {
            self.bit[base_at + 1, 0];
            self.tree[base_at + LENGTH_MIDDLE + position * 8, 3, v - 8];
            return;
        };
        self.bit[base_at + 1, 1];
        self.tree[base_at + LENGTH_HIGH, 8, v - 16];
    }

    private op match_distance[self: Encoder, length: i64, distance: i64] {
        expr d     = distance - 1;
        expr class = if_less[length - MIN_MATCH, 3];
        if[d < 4] {
            self.tree[SLOT + class * 64, 6, d];
            return;
        };
        expr high  = 63 - integers::clz[d as u64];
        expr slot  = high * 2 + ((d >> (high - 1)) & 1);
        expr low   = high - 1;
        expr first = (2 | (slot & 1)) << low;
        self.tree[SLOT + class * 64, 6, slot];
        if[slot < 14] {
            self.tree_reversed[SPECIAL + first - slot, low, d - first];
            return;
        };
        self.even_bits[low - 4, (d - first) >> 4];
        self.tree_reversed[ALIGN, 4, d & 15];
    }

    // The byte at src[at], where the dictionary holds everything before it.
    op literal[self: Encoder, at: i64] {
        expr position = at & ((1 << PB) - 1);
        expr state    = self.state;
        expr c        = self.src[at] as i64;
        self.bit[IS_MATCH + state * 16 + position, 0];
        mut before: i64 = 0;
        if[at > 0] { set before = self.src[at - 1] as i64; };
        expr base_at = LITERAL + 768 * (before >> (8 - LC));
        mut m: i64   = 1;
        mut k: i64   = 7;
        if[state >= FIRST_MATCH_STATE] {
            expr other = self.src[at - self.rep0] as i64;
            limit[k >= 0] {
                expr want = (other >> k) & 1;
                expr b    = (c >> k) & 1;
                self.bit[base_at + 256 + (want << 8) + m, b];
                set m = (m << 1) | b;
                set k -= 1;
                if[b != want] { break; };
            };
        };
        limit[k >= 0] {
            expr b = (c >> k) & 1;
            self.bit[base_at + m, b];
            set m = (m << 1) | b;
            set k -= 1;
        };
        set self.state = after_literal[state];
    }

    // whether the latest distance has the byte at src[at]
    op goes_on[self: Encoder, at: i64] return[bool] {
        return self.rep0 <= at && self.src[at - self.rep0] == self.src[at];
    }

    // That byte by one byte of the latest distance.
    op short[self: Encoder, at: i64] {
        expr position = at & ((1 << PB) - 1);
        expr state    = self.state;
        self.bit[IS_MATCH + state * 16 + position, 1];
        self.bit[IS_REP + state, 1];
        self.bit[IS_REP0 + state, 0];
        self.bit[REP0_LONG + state * 16 + position, 0];
        set self.state = after_match[state, 2];
    }

    op copied[self: Encoder, at: i64, length: i64, distance: i64] {
        expr position = at & ((1 << PB) - 1);
        expr state    = self.state;
        self.bit[IS_MATCH + state * 16 + position, 1];
        if[distance != self.rep0 && distance != self.rep1 && distance != self.rep2 && distance != self.rep3] {
            self.bit[IS_REP + state, 0];
            self.match_length[LENGTH, position, length];
            self.match_distance[length, distance];
            set self.rep3  = self.rep2;
            set self.rep2  = self.rep1;
            set self.rep1  = self.rep0;
            set self.rep0  = distance;
            set self.state = after_match[state, 0];
            return;
        };
        self.bit[IS_REP + state, 1];
        if[distance == self.rep0] {
            self.bit[IS_REP0 + state, 0];
            self.bit[REP0_LONG + state * 16 + position, 1];
        } else {
            self.bit[IS_REP0 + state, 1];
            if[distance == self.rep1] {
                self.bit[IS_REP1 + state, 0];
            } else {
                self.bit[IS_REP1 + state, 1];
                if[distance == self.rep2] {
                    self.bit[IS_REP2 + state, 0];
                } else {
                    self.bit[IS_REP2 + state, 1];
                    set self.rep3 = self.rep2;
                };
                set self.rep2 = self.rep1;
            };
            set self.rep1 = self.rep0;
            set self.rep0 = distance;
        };
        self.match_length[REP_LENGTH, position, length];
        set self.state = after_match[state, 1];
    }
}

internal func encoder_new[src: slice[u8], dst: mut slice[u8]] return[Encoder from src, dst] {
    return Encoder[
        src = src,
        dst = dst,
        at = 0,
        full = false,
        low = 0,
        range = 0,
        held = 0,
        held_ones = 0,
        state = 0,
        rep0 = 1,
        rep1 = 1,
        rep2 = 1,
        rep3 = 1,
    ];
}

/*
 * What to encode next. The matcher's triples come a stretch at a time and are
 * handed out one literal or one match at a time, so that whoever is encoding
 * can stop after any of them.
 */
store Plan {
    src:          slice[u8];
    log:          i64;  // the window's
    weighing:     bool; // whether it is the parser that decides, not the matcher
    mut parser:   Parser;
    mut m:        matcher::Matcher;
    mut at:       i64; // the next byte of src
    mut literals: i64; // so many of them, and then ...
    mut length:   i64; // ... this match, if not 0
    mut distance: i64;
    mut next:     i64; // the triple after it
    mut count:    i64;
    mut stretch:  i64; // where the triples' stretch of src ends

    // The same as step, by the parser.
    private op weighed[self: Plan, e: Encoder] return[bool] {
        if[self.at >= (self.src.len as i64)] { return false; };
        if[self.parser.first == self.parser.last] {
            self.parser.plan[e.prob[..], e.state, [e.rep0, e.rep1, e.rep2, e.rep3], self.at];
        };
        expr k      = self.parser.first * 2;
        expr length = self.parser.way[k] as i64;
        expr d      = self.parser.way[k + 1] as i64;
        set self.parser.first += 1;
        if[length > 1] {
            e.copied[self.at, length, d];
        } elif[d > 0 && e.goes_on[self.at]] {
            e.short[self.at];
        } else {
            e.literal[self.at];
        };
        set self.at += length;
        return true;
    }

    // Encode one more symbol; false when src is used up.
    op step[self: Plan, e: Encoder] return[bool] {
        if[self.weighing] { return self.weighed[e]; };
        if[self.literals > 0] {
            if[e.state >= FIRST_MATCH_STATE && e.goes_on[self.at]] { e.short[self.at]; } else { e.literal[self.at]; };
            set self.at += 1;
            set self.literals -= 1;
            return true;
        };
        if[self.length > 0] {
            e.copied[self.at, self.length, self.distance];
            set self.at += self.length;
            set self.length = 0;
            return true;
        };
        if[self.next < self.count] {
            expr t            = self.next * 3;
            set self.literals = self.m.triples[t] as i64;
            set self.length   = self.m.triples[t + 1] as i64;
            set self.distance = self.m.triples[t + 2] as i64;
            set self.next += 1;
            return self.step[e];
        };
        if[self.at < self.stretch] {
            set self.literals = self.stretch - self.at;
            return self.step[e];
        };
        expr n = self.m.src.len as i64;
        if[self.at >= n] { return false; };
        set self.count   = self.m.parse[self.at, if_less[self.at + STRETCH, n]];
        set self.stretch = self.m.next;
        set self.next    = 0;
        return self.step[e];
    }
}

const STRETCH: i64 = 262144;

internal func plan_new[src: slice[u8], work: mut slice[u32], level: i64] return[Plan from src, work] {
    expr by      = matcher::clamp_level[level];
    expr size    = work.len as i64;
    expr n       = src.len as i64;
    mut log: i64 = 0;
    mut some     = size; // the matcher's share
    if[by >= FIRST_WEIGHED] {
        set log = tree_log[size - matcher::MIN_MATCHER_WORK - PARSER_WORK, n, MAX_WINDOW_LOG];
        // a short window is no good, however well it is used
        if[(1 << log) < n && log < 16] { set log = 0; };
        if[log > 0] { set some = matcher::MIN_MATCHER_WORK; };
    };
    mut m = matcher::matcher_new[src, work[0 until some], SEARCH[by], MAX_WINDOW_LOG, 0, MAX_MATCH, 0];
    // what the format starts with; the matcher finds nothing without any
    over[k = 0 until 3] { set m.recent[k] = 1; };
    mut window = log;
    if[log == 0] { set window = m.window_log; };
    return Plan[
        src = src,
        log = window,
        weighing = log > 0,
        parser = parser_new[src, work[some until size], log, NICE[by], DEPTH[by], SURE[by]],
        m = m,
        at = 0,
        literals = 0,
        length = 0,
        distance = 0,
        next = 0,
        count = 0,
        stretch = 0,
    ];
}

// the most that n bytes can take
func max_compressed_len[n: i64] return[i64] {
    return 32 + n + n / 8;
}

/*
 * Encode src as a .lzma file, with its size in front. work holds MIN_WORK
 * entries or more (work_len says what is worth giving), level is 1 (fast) to
 * 9 (small). dst never needs more than max_compressed_len[src.len] bytes.
 */
func compress[src: slice[u8], dst: mut slice[u8], work: mut slice[u32], level: i64] return[i64!error::CompError] {
    matcher::check_input[src, work]?;
    if[(dst.len as i64) < HEADER_LEN + 5] { return Err[error::CompError.OutputTooSmall]; };
    mut plan   = plan_new[src, work, level];
    set dst[0] = PROPERTIES;
    store32[dst, 1, (1 << if_less[plan.log + 1, 31]) as u32];
    store64[dst, 5, src.len];
    mut e = encoder_new[src, dst];
    e.reset[];
    e.open[HEADER_LEN];
    limit[plan.step[e] && !e.full] {};
    expr n = e.close[];
    if[e.full] { return Err[error::CompError.OutputTooSmall]; };
    return Ok[n];
}
