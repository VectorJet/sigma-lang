/*
 * std/comp/lzma/decode — the LZMA decoder, for .lzma files and for the
 * chunks of LZMA2. The destination is the dictionary.
 */

mode[functional];

use[std::comp::error];
use[std::comp::lzma];
use[UNALIGNED, copy_match, load64, peek64 from std::comp::wire];
use[raw_at from std::core::memory];

// how far from the ends of the coded data and of the output run_inside stays
private const READ_ROOM: i64  = 48;
private const WRITE_ROOM: i64 = 320;

// after_literal, four bits a state
private const AFTER_LITERAL: i64 = 0x546543210000;

// `each[8] { ... };` is its block eight times over. A branch for each bit of a
// tree is foreseen better than one for all of them, by a tenth where bits are
// hard to foresee.
syntax stmt each "[" times: expr "]" body: block => repeated;
@comptime func repeated[times: i64, body: code] return[expr] {
    mut all    = @ast {};
    mut k: i64 = 0;
    limit[k < times][k += 1] {
        set all = all ++ @ast {
            if[true] {
                body;
            };
        };
    };
    return all;
}

store Decoder {
    src:         slice[u8];
    mut at:      i64; // the next byte of src
    mut end:     i64; // where the coded data ends
    mut range:   u32;
    mut code:    u32;
    mut state:   i64;
    mut rep0:    i64; // the latest distances
    mut rep1:    i64;
    mut rep2:    i64;
    mut rep3:    i64;
    mut lc:      u32;
    mut lp_mask: i64;
    mut pb_mask: i64;
    mut start:   i64;  // where in dst the dictionary begins
    mut marked:  bool; // the end marker was read
    mut prob:    array[u16, 14148];

    op reset[self: Decoder, p: Properties] {
        over[k = 0 until MODEL_SIZE] { set self.prob[k] = HALF; };
        set self.lc      = p.lc as u32;
        set self.lp_mask = (1 << p.lp) - 1;
        set self.pb_mask = (1 << p.pb) - 1;
        set self.state   = 0;
        set self.rep0    = 1;
        set self.rep1    = 1;
        set self.rep2    = 1;
        set self.rep3    = 1;
    }

    // begin a run of coded data at src[at until end]
    op open[self: Decoder, at: i64, end: i64] return[bool!error::CompError] {
        if[end - at < 5] { return Err[error::CompError.Truncated]; };
        if[self.src[at] != 0] { return Err[error::CompError.CorruptData]; };
        mut code: u32 = 0;
        over[k = 1 until 5] { set code = (code << 8) | (self.src[at + k] as u32); };
        set self.code   = code;
        set self.range  = 4294967295;
        set self.at     = at + 5;
        set self.end    = end;
        set self.marked = false;
        return Ok[true];
    }

    private op refill[self: Decoder] {
        if[self.range < RANGE_LOW] { self.shift_in[]; };
    }

    // Past the end zeros come in; `at` keeps counting, and running over is
    // noticed after the symbol.
    private op shift_in[self: Decoder] {
        mut b: u32 = 0;
        if[self.at < self.end] { set b = self.src[self.at] as u32; };
        set self.at    = self.at +% 1;
        set self.range = self.range << 8;
        set self.code  = (self.code << 8) | b;
    }

    // one bit by the probability at `which`, which learns from it
    private op bit[self: Decoder, which: i64] return[i64] {
        mut range = self.range;
        if[range < RANGE_LOW] {
            self.shift_in[];
            set range = self.range;
        };
        expr p     = self.prob[which] as u32;
        expr bound = (range >> PROB_BITS) *% p;
        expr code  = self.code;
        if[code < bound] {
            set self.range       = bound;
            set self.prob[which] = ((p +% ((PROB_ONE -% p) >> LEARN)) & 0xffff) as u16;
            return 0;
        };
        set self.range       = range -% bound;
        set self.code        = code -% bound;
        set self.prob[which] = ((p -% (p >> LEARN)) & 0xffff) as u16;
        return 1;
    }

    // n bits, highest first, each choosing the next probability; the result
    // still has the 1 it started with above them
    private op tree[self: Decoder, base_at: i64, n: i64] return[i64] {
        mut m: i64 = 1;
        over[k = 0 until n] { set m = (m << 1) | self.bit[base_at + m]; };
        return m;
    }

    private op tree_reversed[self: Decoder, base_at: i64, n: i64] return[i64] {
        mut m: i64 = 1;
        mut v: i64 = 0;
        over[k = 0 until n] {
            expr b = self.bit[base_at + m];
            set m  = (m << 1) | b;
            set v  = v | (b << k);
        };
        return v;
    }

    private op even_bits[self: Decoder, n: i64] return[i64] {
        mut v: i64 = 0;
        over[k = 0 until n] {
            self.refill[];
            set self.range = self.range >> 1;
            set v          = v << 1;
            if[self.code >= self.range] {
                set self.code = self.code -% self.range;
                set v         = v | 1;
            };
        };
        return v;
    }

    private op match_length[self: Decoder, base_at: i64, position: i64] return[i64] {
        if[self.bit[base_at] == 0] {
            return self.tree[base_at + LENGTH_LOW + position * 8, 3] - 8 + MIN_MATCH;
        };
        if[self.bit[base_at + 1] == 0] {
            return self.tree[base_at + LENGTH_MIDDLE + position * 8, 3] + MIN_MATCH;
        };
        return self.tree[base_at + LENGTH_HIGH, 8] - 256 + 16 + MIN_MATCH;
    }

    // a distance not used lately; 0 for the end marker
    private op match_distance[self: Decoder, length: i64] return[i64] {
        mut class = length - MIN_MATCH;
        if[class > 3] { set class = 3; };
        expr slot = self.tree[SLOT + class * 64, 6] - 64;
        if[slot < 4] { return slot + 1; };
        expr low   = (slot >> 1) - 1;
        expr first = (2 | (slot & 1)) << low;
        if[slot < 14] { return first + self.tree_reversed[SPECIAL + first - slot, low] + 1; };
        expr high = self.even_bits[low - 4];
        expr d    = first + (high << 4) + self.tree_reversed[ALIGN, 4];
        if[d == 4294967295] { return 0; };
        return d + 1;
    }

    // the second, third or fourth latest distance, taken out of the list
    private op earlier_distance[self: Decoder, state: i64] return[i64] {
        mut d = self.rep1;
        if[self.bit[IS_REP1 + state] != 0] {
            set d = self.rep2;
            if[self.bit[IS_REP2 + state] != 0] {
                set d         = self.rep3;
                set self.rep3 = self.rep2;
            };
            set self.rep2 = self.rep1;
        };
        return d;
    }

    private op literal[self: Decoder, dst: slice[u8], at: i64] return[i64] {
        mut before: i64 = 0;
        if[at > self.start] { set before = dst[at - 1] as i64; };
        expr context = (((at - self.start) & self.lp_mask) << (self.lc as i64)) | (before >> (8 - (self.lc as i64)));
        expr base_at = LITERAL + 768 * context;
        mut m: i64   = 1;
        if[self.state >= FIRST_MATCH_STATE] {
            // the byte at the latest distance is what it is not; its bits
            // help until the first that differs
            mut other = dst[at - self.rep0] as i64;
            limit[m < 256] {
                set other = other << 1;
                expr want = (other >> 8) & 1;
                expr got  = self.bit[base_at + 256 + (want << 8) + m];
                set m     = (m << 1) | got;
                if[got != want] { break; };
            };
        };
        limit[m < 256] { set m = (m << 1) | self.bit[base_at + m]; };
        return m & 255;
    }

    /*
     * run, for as long as a whole symbol fits before either edge; then, and
     * at the end marker, it stops. Returns where the output is, or -1 when a
     * distance goes back too far.
     *
     * Nothing is called, so all of it stays in registers: `width` is the
     * range and `value` the code, which is never larger.
     *
     * What the raw loads and stores rest on:
     *   - a symbol has at most 48 bits and a bit takes at most one byte, so
     *     READ_ROOM bytes before the end are enough for one;
     *   - it writes at most MAX_MATCH bytes, and copying them up to 24 more,
     *     which WRITE_ROOM allows for;
     *   - every index is into prob: states are below 12, positions below 16,
     *     and lc + lp is at most 4, see the layout in std::comp::lzma;
     *   - a distance is checked against the start of the dictionary before
     *     it is used, and the latest one stays good as the output grows.
     */
    private op run_inside[self: Decoder, dst: mut slice[u8], from_at: i64, stop: i64] return[i64] {
        if[self.at < 0 || self.end > (self.src.len as i64) || from_at <= self.start || self.start < 0 ||
            stop > (dst.len as i64) || self.rep0 < 1 || self.rep0 > from_at - self.start] {
            return from_at;
        };
        @unsafe {
            expr src_at     = bitcast[addr[self.src[0]], i64];
            expr probs      = bitcast[addr[self.prob[0]], i64];
            expr first      = bitcast[addr[dst[0]], i64] +% self.start;
            expr from_limit = src_at +% self.end -% READ_ROOM;
            expr out_limit  = bitcast[addr[dst[0]], i64] +% stop -% WRITE_ROOM;
            expr lp_mask    = self.lp_mask;
            expr pb_mask    = self.pb_mask;
            expr lc         = self.lc as i64;
            mut from_       = src_at +% self.at;
            mut out         = bitcast[addr[dst[0]], i64] +% from_at;
            mut width: u64  = self.range as u64;
            mut value: u64  = self.code as u64;
            mut state       = self.state;
            mut rep0        = self.rep0;
            mut rep1        = self.rep1;
            mut rep2        = self.rep2;
            mut rep3        = self.rep3;
            mut good        = true;
            mut cell        = raw_at[probs];
            mut p: u64      = 0;
            mut bound: u64  = 0;
            limit[from_ < from_limit && out < out_limit] {
                expr position = (out -% first) & pb_mask;
                mut hit       = false;
                // a match, or a literal?
                if[width < 0x1000000] {
                    set width = width << 8;
                    set value = (value << 8) | (deref[raw_at[from_], u8] as u64);
                    set from_ = from_ +% 1;
                };
                set cell  = raw_at[probs +% ((IS_MATCH +% (state << 4) +% position) << 1)];
                set p     = deref[cell, u16] as u64;
                set bound = (width >> 11) *% p;
                if[value < bound] {
                    set width            = bound;
                    set deref[cell, u16] = ((p +% ((2048 -% p) >> 5)) & 0xffff) as u16;
                } else {
                    set width            = width -% bound;
                    set value            = value -% bound;
                    set deref[cell, u16] = ((p -% (p >> 5)) & 0xffff) as u16;
                    set hit              = true;
                };
                if[!hit] {
                    expr before  = deref[raw_at[out -% 1], u8] as i64;
                    expr context = (((out -% first) & lp_mask) << lc) | (before >> (8 -% lc));
                    expr tree    = probs +% ((LITERAL +% 768 *% context) << 1);
                    mut m: i64   = 1;
                    if[state >= FIRST_MATCH_STATE] {
                        // see literal: `same` is 256 until the first bit that differs
                        mut other     = (deref[raw_at[out -% rep0], u8] as i64) << 1;
                        mut same: i64 = 256;
                        each[8] {
                            expr want = other & same;
                            if[width < 0x1000000] {
                                set width = width << 8;
                                set value = (value << 8) | (deref[raw_at[from_], u8] as u64);
                                set from_ = from_ +% 1;
                            };
                            set cell  = raw_at[tree +% ((same +% want +% m) << 1)];
                            set p     = deref[cell, u16] as u64;
                            set bound = (width >> 11) *% p;
                            if[value < bound] {
                                set width            = bound;
                                set deref[cell, u16] = ((p +% ((2048 -% p) >> 5)) & 0xffff) as u16;
                                set m                = m << 1;
                                set same             = same & ~want;
                            } else {
                                set width            = width -% bound;
                                set value            = value -% bound;
                                set deref[cell, u16] = ((p -% (p >> 5)) & 0xffff) as u16;
                                set m                = (m << 1) | 1;
                                set same             = want;
                            };
                            set other = other << 1;
                        };
                    } else {
                        each[8] {
                            if[width < 0x1000000] {
                                set width = width << 8;
                                set value = (value << 8) | (deref[raw_at[from_], u8] as u64);
                                set from_ = from_ +% 1;
                            };
                            set cell  = raw_at[tree +% (m << 1)];
                            set p     = deref[cell, u16] as u64;
                            set bound = (width >> 11) *% p;
                            if[value < bound] {
                                set width            = bound;
                                set deref[cell, u16] = ((p +% ((2048 -% p) >> 5)) & 0xffff) as u16;
                                set m                = m << 1;
                            } else {
                                set width            = width -% bound;
                                set value            = value -% bound;
                                set deref[cell, u16] = ((p -% (p >> 5)) & 0xffff) as u16;
                                set m                = (m << 1) | 1;
                            };
                        };
                    };
                    set deref[raw_at[out], u8] = (m & 255) as u8;
                    set out                    = out +% 1;
                    set state                  = (AFTER_LITERAL >> (state << 2)) & 15;
                    continue;
                };

                mut lengths     = LENGTH;
                mut fresh       = true;
                mut length: i64 = 0;
                expr had_match  = state >= FIRST_MATCH_STATE;
                if[width < 0x1000000] {
                    set width = width << 8;
                    set value = (value << 8) | (deref[raw_at[from_], u8] as u64);
                    set from_ = from_ +% 1;
                };
                set cell  = raw_at[probs +% ((IS_REP +% state) << 1)];
                set p     = deref[cell, u16] as u64;
                set bound = (width >> 11) *% p;
                if[value < bound] {
                    set width            = bound;
                    set deref[cell, u16] = ((p +% ((2048 -% p) >> 5)) & 0xffff) as u16;
                } else {
                    set width            = width -% bound;
                    set value            = value -% bound;
                    set deref[cell, u16] = ((p -% (p >> 5)) & 0xffff) as u16;
                    set fresh            = false;
                };
                if[fresh] {
                    set rep3 = rep2;
                    set rep2 = rep1;
                    set rep1 = rep0;
                    if[had_match] { set state = 10; } else { set state = 7; };
                } else {
                    set lengths = REP_LENGTH;
                    mut latest  = false;
                    if[width < 0x1000000] {
                        set width = width << 8;
                        set value = (value << 8) | (deref[raw_at[from_], u8] as u64);
                        set from_ = from_ +% 1;
                    };
                    set cell  = raw_at[probs +% ((IS_REP0 +% state) << 1)];
                    set p     = deref[cell, u16] as u64;
                    set bound = (width >> 11) *% p;
                    if[value < bound] {
                        set width            = bound;
                        set deref[cell, u16] = ((p +% ((2048 -% p) >> 5)) & 0xffff) as u16;
                        set latest           = true;
                    } else {
                        set width            = width -% bound;
                        set value            = value -% bound;
                        set deref[cell, u16] = ((p -% (p >> 5)) & 0xffff) as u16;
                    };
                    if[latest] {
                        if[width < 0x1000000] {
                            set width = width << 8;
                            set value = (value << 8) | (deref[raw_at[from_], u8] as u64);
                            set from_ = from_ +% 1;
                        };
                        set cell  = raw_at[probs +% ((REP0_LONG +% (state << 4) +% position) << 1)];
                        set p     = deref[cell, u16] as u64;
                        set bound = (width >> 11) *% p;
                        if[value < bound] {
                            set width            = bound;
                            set deref[cell, u16] = ((p +% ((2048 -% p) >> 5)) & 0xffff) as u16;
                            set length           = 1;
                        } else {
                            set width            = width -% bound;
                            set value            = value -% bound;
                            set deref[cell, u16] = ((p -% (p >> 5)) & 0xffff) as u16;
                        };
                    } else {
                        mut d   = rep1;
                        set hit = false;
                        if[width < 0x1000000] {
                            set width = width << 8;
                            set value = (value << 8) | (deref[raw_at[from_], u8] as u64);
                            set from_ = from_ +% 1;
                        };
                        set cell  = raw_at[probs +% ((IS_REP1 +% state) << 1)];
                        set p     = deref[cell, u16] as u64;
                        set bound = (width >> 11) *% p;
                        if[value < bound] {
                            set width            = bound;
                            set deref[cell, u16] = ((p +% ((2048 -% p) >> 5)) & 0xffff) as u16;
                        } else {
                            set width            = width -% bound;
                            set value            = value -% bound;
                            set deref[cell, u16] = ((p -% (p >> 5)) & 0xffff) as u16;
                            set hit              = true;
                        };
                        if[hit] {
                            set d   = rep2;
                            set hit = false;
                            if[width < 0x1000000] {
                                set width = width << 8;
                                set value = (value << 8) | (deref[raw_at[from_], u8] as u64);
                                set from_ = from_ +% 1;
                            };
                            set cell  = raw_at[probs +% ((IS_REP2 +% state) << 1)];
                            set p     = deref[cell, u16] as u64;
                            set bound = (width >> 11) *% p;
                            if[value < bound] {
                                set width            = bound;
                                set deref[cell, u16] = ((p +% ((2048 -% p) >> 5)) & 0xffff) as u16;
                            } else {
                                set width            = width -% bound;
                                set value            = value -% bound;
                                set deref[cell, u16] = ((p -% (p >> 5)) & 0xffff) as u16;
                                set hit              = true;
                            };
                            if[hit] {
                                set d    = rep3;
                                set rep3 = rep2;
                            };
                            set rep2 = rep1;
                        };
                        set rep1 = rep0;
                        set rep0 = d;
                    };
                    if[had_match] { set state = 11; } elif[length == 1] { set state = 9; } else { set state = 8; };
                };

                if[length == 0] {
                    // which tree the length is in, how large it is, and what
                    // to add to what comes out with the 1 above it
                    mut tree      = probs +% ((lengths +% LENGTH_LOW +% (position << 3)) << 1);
                    mut size: i64 = 8;
                    mut more: i64 = MIN_MATCH - 8;
                    set hit       = false;
                    if[width < 0x1000000] {
                        set width = width << 8;
                        set value = (value << 8) | (deref[raw_at[from_], u8] as u64);
                        set from_ = from_ +% 1;
                    };
                    set cell  = raw_at[probs +% (lengths << 1)];
                    set p     = deref[cell, u16] as u64;
                    set bound = (width >> 11) *% p;
                    if[value < bound] {
                        set width            = bound;
                        set deref[cell, u16] = ((p +% ((2048 -% p) >> 5)) & 0xffff) as u16;
                    } else {
                        set width            = width -% bound;
                        set value            = value -% bound;
                        set deref[cell, u16] = ((p -% (p >> 5)) & 0xffff) as u16;
                        set hit              = true;
                    };
                    if[hit] {
                        set tree = probs +% ((lengths +% LENGTH_HIGH) << 1);
                        set size = 256;
                        set more = MIN_MATCH + 16 - 256;
                        if[width < 0x1000000] {
                            set width = width << 8;
                            set value = (value << 8) | (deref[raw_at[from_], u8] as u64);
                            set from_ = from_ +% 1;
                        };
                        set cell  = raw_at[probs +% ((lengths +% 1) << 1)];
                        set p     = deref[cell, u16] as u64;
                        set bound = (width >> 11) *% p;
                        if[value < bound] {
                            set width            = bound;
                            set deref[cell, u16] = ((p +% ((2048 -% p) >> 5)) & 0xffff) as u16;
                            set tree             = probs +% ((lengths +% LENGTH_MIDDLE +% (position << 3)) << 1);
                            set size             = 8;
                            set more             = MIN_MATCH;
                        } else {
                            set width            = width -% bound;
                            set value            = value -% bound;
                            set deref[cell, u16] = ((p -% (p >> 5)) & 0xffff) as u16;
                        };
                    };
                    mut m: i64 = 1;
                    limit[m < size] {
                        if[width < 0x1000000] {
                            set width = width << 8;
                            set value = (value << 8) | (deref[raw_at[from_], u8] as u64);
                            set from_ = from_ +% 1;
                        };
                        set cell  = raw_at[tree +% (m << 1)];
                        set p     = deref[cell, u16] as u64;
                        set bound = (width >> 11) *% p;
                        if[value < bound] {
                            set width            = bound;
                            set deref[cell, u16] = ((p +% ((2048 -% p) >> 5)) & 0xffff) as u16;
                            set m                = m << 1;
                        } else {
                            set width            = width -% bound;
                            set value            = value -% bound;
                            set deref[cell, u16] = ((p -% (p >> 5)) & 0xffff) as u16;
                            set m                = (m << 1) | 1;
                        };
                    };
                    set length = m +% more;
                };

                if[fresh] {
                    mut class = length -% MIN_MATCH;
                    if[class > 3] { set class = 3; };
                    mut tree   = probs +% ((SLOT +% (class << 6)) << 1);
                    mut m: i64 = 1;
                    limit[m < 64] {
                        if[width < 0x1000000] {
                            set width = width << 8;
                            set value = (value << 8) | (deref[raw_at[from_], u8] as u64);
                            set from_ = from_ +% 1;
                        };
                        set cell  = raw_at[tree +% (m << 1)];
                        set p     = deref[cell, u16] as u64;
                        set bound = (width >> 11) *% p;
                        if[value < bound] {
                            set width            = bound;
                            set deref[cell, u16] = ((p +% ((2048 -% p) >> 5)) & 0xffff) as u16;
                            set m                = m << 1;
                        } else {
                            set width            = width -% bound;
                            set value            = value -% bound;
                            set deref[cell, u16] = ((p -% (p >> 5)) & 0xffff) as u16;
                            set m                = (m << 1) | 1;
                        };
                    };
                    expr slot = m -% 64;
                    set rep0  = slot;
                    if[slot >= 4] {
                        mut low  = (slot >> 1) -% 1;
                        set rep0 = (2 | (slot & 1)) << low;
                        set tree = probs +% ((SPECIAL +% rep0 -% slot) << 1);
                        if[slot >= 14] {
                            // the high bits, all but four, are even chances
                            mut high: u64 = 0;
                            limit[low > 4] {
                                if[width < 0x1000000] {
                                    set width = width << 8;
                                    set value = (value << 8) | (deref[raw_at[from_], u8] as u64);
                                    set from_ = from_ +% 1;
                                };
                                set width = width >> 1;
                                set high  = high << 1;
                                if[value >= width] {
                                    set value = value -% width;
                                    set high  = high | 1;
                                };
                                set low = low -% 1;
                            };
                            set rep0 = rep0 +% ((high << 4) as i64);
                            set tree = probs +% (ALIGN << 1);
                        };
                        // lowest bit first
                        mut place: i64 = 1;
                        expr full      = 1 << low;
                        set m          = 1;
                        limit[place < full] {
                            if[width < 0x1000000] {
                                set width = width << 8;
                                set value = (value << 8) | (deref[raw_at[from_], u8] as u64);
                                set from_ = from_ +% 1;
                            };
                            set cell  = raw_at[tree +% (m << 1)];
                            set p     = deref[cell, u16] as u64;
                            set bound = (width >> 11) *% p;
                            if[value < bound] {
                                set width            = bound;
                                set deref[cell, u16] = ((p +% ((2048 -% p) >> 5)) & 0xffff) as u16;
                                set m                = m << 1;
                            } else {
                                set width            = width -% bound;
                                set value            = value -% bound;
                                set deref[cell, u16] = ((p -% (p >> 5)) & 0xffff) as u16;
                                set m                = (m << 1) | 1;
                                set rep0             = rep0 +% place;
                            };
                            set place = place << 1;
                        };
                    };
                    set rep0 = rep0 +% 1;
                    if[rep0 == 4294967296] {
                        set self.marked = true;
                        break;
                    };
                };
                if[rep0 > out -% first] {
                    set good = false;
                    break;
                };

                mut to_at = out;
                mut back  = out -% rep0;
                set out   = out +% length;
                if[rep0 < 8] {
                    // eight bytes one by one; from there on a multiple of the
                    // distance that is 8 or more reaches no further back
                    expr eight = to_at +% 8;
                    limit[to_at < eight] {
                        set deref[raw_at[to_at], u8] = deref[raw_at[back], u8];
                        set to_at                    = to_at +% 1;
                        set back                     = back +% 1;
                    };
                    set back = to_at -% ((0x0e0c0a0809080800 >> (rep0 << 3)) & 255);
                };
                limit {
                    set deref[raw_at[to_at], u64]      = peek64[back];
                    set deref[raw_at[to_at +% 8], u64] = peek64[back +% 8];
                    set to_at                          = to_at +% 16;
                    set back                           = back +% 16;
                    if[to_at >= out] { break; };
                };
            };
            set self.at    = from_ -% src_at;
            set self.range = width as u32;
            set self.code  = value as u32;
            set self.state = state;
            set self.rep0  = rep0;
            set self.rep1  = rep1;
            set self.rep2  = rep2;
            set self.rep3  = rep3;
            if[!good] { return 0 - 1; };
            return out -% first +% self.start;
        };
    }

    /*
     * Decode until dst is filled up to `stop`, or the end marker if one is
     * allowed. Returns where the output is.
     */
    op run[self: Decoder, dst: mut slice[u8], from_at: i64, stop: i64] return[i64!error::CompError] {
        mut at = from_at;
        limit[at < stop] {
            if[self.at > self.end] { return Err[error::CompError.Truncated]; };
            if[UNALIGNED && at > self.start && self.end - self.at > READ_ROOM && stop - at > WRITE_ROOM] {
                set at = self.run_inside[dst, at, stop];
                if[at < 0] { return Err[error::CompError.CorruptData]; };
                if[self.marked] { return Ok[at]; };
            };
            expr position = (at - self.start) & self.pb_mask;
            expr state    = self.state;
            if[self.bit[IS_MATCH + state * 16 + position] == 0] {
                set dst[at] = self.literal[dst, at] as u8;
                set at += 1;
                set self.state = after_literal[state];
                continue;
            };
            mut length: i64 = 1;
            if[self.bit[IS_REP + state] == 0] {
                set length     = self.match_length[LENGTH, position];
                expr d         = self.match_distance[length];
                set self.state = after_match[state, 0];
                if[d == 0] {
                    set self.marked = true;
                    return Ok[at];
                };
                set self.rep3 = self.rep2;
                set self.rep2 = self.rep1;
                set self.rep1 = self.rep0;
                set self.rep0 = d;
            } elif[self.bit[IS_REP0 + state] == 0] {
                if[self.bit[REP0_LONG + state * 16 + position] == 0] {
                    set self.state = after_match[state, 2];
                } else {
                    set length     = self.match_length[REP_LENGTH, position];
                    set self.state = after_match[state, 1];
                };
            } else {
                expr d         = self.earlier_distance[state];
                set self.rep1  = self.rep0;
                set self.rep0  = d;
                set length     = self.match_length[REP_LENGTH, position];
                set self.state = after_match[state, 1];
            };
            if[self.rep0 > at - self.start] { return Err[error::CompError.CorruptData]; };
            if[length > stop - at] { return Err[error::CompError.CorruptData]; };
            copy_match[dst, at, self.rep0, length, dst.len as i64];
            set at += length;
        };
        return Ok[at];
    }

    // whether the next symbol, with the output at `at`, is the end marker
    op at_marker[self: Decoder, at: i64] return[bool] {
        expr position = (at - self.start) & self.pb_mask;
        if[self.bit[IS_MATCH + self.state * 16 + position] == 0 || self.bit[IS_REP + self.state] != 0] {
            return false;
        };
        return self.match_distance[self.match_length[LENGTH, position]] == 0;
    }

    // whether the coded data was used up and left nothing over
    op closed[self: Decoder] return[bool] {
        self.refill[];
        return self.at == self.end && self.code == 0;
    }
}

internal func decoder_new[src: slice[u8]] return[Decoder] {
    return Decoder[
        src = src,
        at = 0,
        end = 0,
        range = 0,
        code = 0,
        state = 0,
        rep0 = 1,
        rep1 = 1,
        rep2 = 1,
        rep3 = 1,
        lc = 0,
        lp_mask = 0,
        pb_mask = 0,
        start = 0,
        marked = false,
    ];
}

const HEADER_LEN: i64 = 13;

// The size a .lzma file says it has; -1 when it does not say.
func decompressed_len[src: slice[u8]] return[i64!error::CompError] {
    if[(src.len as i64) < HEADER_LEN] { return Err[error::CompError.Truncated]; };
    expr size = load64[src, 5];
    if[size == 0xffffffffffffffff] { return Ok[0 - 1]; };
    // more than 256 GiB is a file of some other kind
    if[size >> 38 != 0] { return Err[error::CompError.CorruptData]; };
    return Ok[size as i64];
}

// Decode a .lzma file (the format before .xz: LZMA with no checksum). dst has
// to hold all of the output. Returns the number of bytes written.
func decompress[src: slice[u8], dst: mut slice[u8]] return[i64!error::CompError] {
    expr size = decompressed_len[src]?;
    if[size > (dst.len as i64)] { return Err[error::CompError.OutputTooSmall]; };
    mut d = decoder_new[src];
    d.reset[read_properties[src[0]]?];
    d.open[HEADER_LEN, src.len as i64]?;
    if[size < 0] {
        // a marker has to end it
        expr at = d.run[dst, 0, dst.len as i64]?;
        if[!d.marked] {
            if[d.at > d.end] { return Err[error::CompError.Truncated]; };
            if[!d.at_marker[at]] { return Err[error::CompError.OutputTooSmall]; };
        };
        if[!d.closed[]] { return Err[error::CompError.CorruptData]; };
        return Ok[at];
    };
    if[d.run[dst, 0, size]? != size] { return Err[error::CompError.CorruptData]; };
    // a marker may still follow, but nothing else
    if[!d.marked && !d.closed[] && (!d.at_marker[size] || !d.closed[])] {
        return Err[error::CompError.CorruptData];
    };
    return Ok[size];
}
