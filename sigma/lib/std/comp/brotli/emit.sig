/*
 * std/comp/brotli/emit — the two passes of the brotli encoder over the
 * commands of a meta-block: one settles their codes and counts them, the
 * other writes them. They are what takes the time besides finding matches,
 * so both work on raw addresses and call nothing.
 */

mode[functional];

use[std::comp::bitsink];
use[std::comp::brotli];
use[poke64 from std::comp::wire];
use[std::core::integers];
use[raw_at from std::core::memory];

// a meta-block is at most this long, so that a word of a triple has room for
// a command's number above a literal run's length
private const RUN_BITS: i64 = 20;

const LAST_SHIFT: i64 = 40;

/*
 * Turn the count triples (literals, match length, distance) in t into what
 * put_commands wants: the number of the command above the first, and the
 * distance's extra bits << 6 | code. Counts the commands, the distance codes
 * and the literals of src[start until end], these by context where `contexts`
 * is not empty. `recent` are the last four distances, before and after.
 * Returns how many extra bits there are to write, and from bit LAST_SHIFT on
 * the number + 1 of the command that ends it, which has only literals; 0 for
 * none. With T u8 it only counts, and leaves t alone.
 */
internal func settle[T][
    src: slice[u8],
    start: i64,
    end: i64,
    t: mut slice[u32],
    count: i64,
    recent: mut slice[i64],
    contexts: slice[u8],
    literals: mut slice[u32],
    commands: mut slice[u32],
    distances: mut slice[u32],
] return[i64] {
    if[start < 0 || start >= end || end > (src.len as i64) || end - start >= 1 << RUN_BITS || count < 0 || count * 3 > (t.len as i64)] { halt; };
    if[recent.len < 4 || literals.len < 16384 || commands.len < 704 || distances.len < 64] { halt; };
    if[contexts.len > 0 && contexts.len < 512] { halt; };
    mut extra: i64 = 0;
    mut last: i64  = 0;
    @unsafe {
        expr src_at      = bitcast[addr[src[0]], i64];
        expr literals_at = bitcast[addr[literals[0]], i64];
        expr commands_at = bitcast[addr[commands[0]], i64];
        expr codes_at    = bitcast[addr[distances[0]], i64];
        mut near_at: i64 = 0;
        if[contexts.len > 0] { set near_at = bitcast[addr[contexts[0]], i64]; };
        mut r0     = recent[0];
        mut r1     = recent[1];
        mut r2     = recent[2];
        mut r3     = recent[3];
        mut p      = start;
        mut k: i64 = 0;
        limit[k <= count] {
            mut run      = end -% p;
            mut len: i64 = 2; // nobody looks at the length of a last command
            mut at: i64  = 0;
            if[k < count] {
                set at  = bitcast[addr[t[k * 3]], i64];
                set run = deref[raw_at[at], u32] as i64;
                set len = deref[raw_at[at +% 4], u32] as i64;
            } elif[run == 0] {
                break;
            };
            if[run > end -% p] { halt; };
            mut q    = src_at +% p;
            expr far = q +% run;
            if[near_at == 0] {
                limit[q < far] {
                    expr cell            = raw_at[literals_at +% ((deref[raw_at[q], u8] as i64) << 2)];
                    set deref[cell, u32] = deref[cell, u32] +% 1;
                    set q                = q +% 1;
                };
            } elif[run != 0] {
                mut c1: i64 = 0;
                mut c2: i64 = 0;
                if[p > 0] { set c1 = deref[raw_at[q -% 1], u8] as i64; };
                if[p > 1] { set c2 = deref[raw_at[q -% 2], u8] as i64; };
                limit[q < far] {
                    expr row             = (deref[raw_at[near_at +% c1], u8] | deref[raw_at[near_at +% 256 +% c2], u8]) as i64;
                    expr b               = deref[raw_at[q], u8] as i64;
                    expr cell            = raw_at[literals_at +% (((row << 8) +% b) << 2)];
                    set deref[cell, u32] = deref[cell, u32] +% 1;
                    set c2               = c1;
                    set c1               = b;
                    set q                = q +% 1;
                };
            };

            mut code: i64 = 0;
            mut word: i64 = 0;
            if[k < count] {
                expr d = deref[raw_at[at +% 8], u32] as i64;
                if[d != r0] {
                    if[d == r1] {
                        set code = 1;
                    } elif[d == r2] {
                        set code = 2;
                    } elif[d == r3] {
                        set code = 3;
                    } elif[((d -% r0 +% 3) as[truncate, u64]) < 7] {
                        // -1 +1 -2 +2 -3 +3 of the last, then of the one before
                        set code = 3 +% (d -% r0) *% 2;
                        if[d < r0] { set code = 2 +% (r0 -% d) *% 2; };
                    } elif[((d -% r1 +% 3) as[truncate, u64]) < 7] {
                        set code = 9 +% (d -% r1) *% 2;
                        if[d < r1] { set code = 8 +% (r1 -% d) *% 2; };
                    } else {
                        expr v    = d +% 3;
                        expr bits = 62 -% integers::clz[v as[truncate, u64]];
                        expr high = (v >> bits) & 1;
                        set word  = (v -% ((2 +% high) << bits)) << 6;
                        set code  = 14 +% (bits << 1) +% high;
                        set extra = extra +% bits;
                    };
                    set r3 = r2;
                    set r2 = r1;
                    set r1 = r0;
                    set r0 = d;
                };
            };

            // the code of a run of literals: two a power of two from 6 on ...
            mut ic = run;
            if[run >= 6] {
                expr b = 62 -% integers::clz[(run -% 2) as[truncate, u64]];
                set ic = (b << 1) +% ((run -% 2) >> b) +% 2;
                if[run >= 130] {
                    set ic = 16;
                    if[run >= 194] { set ic = 17; };
                    if[run >= 322] { set ic = 18; };
                    if[run >= 578] { set ic = 19; };
                    if[run >= 1090] { set ic = 20; };
                    if[run >= 2114] { set ic = 21; };
                    if[run >= 6210] { set ic = 22; };
                    if[run >= 22594] { set ic = 23; };
                };
            };
            // ... and of a match, from 10 on
            mut cc = len -% 2;
            if[len >= 10] {
                expr b = 62 -% integers::clz[(len -% 6) as[truncate, u64]];
                set cc = (b << 1) +% ((len -% 6) >> b) +% 4;
                if[len >= 134] {
                    set cc = 18;
                    if[len >= 198] { set cc = 19; };
                    if[len >= 326] { set cc = 20; };
                    if[len >= 582] { set cc = 21; };
                    if[len >= 1094] { set cc = 22; };
                    if[len >= 2118] { set cc = 23; };
                };
            };
            mut command = ((ic & 7) << 3) | (cc & 7);
            if[code == 0 && ic < 8 && cc < 16] {
                // the distance is left out
                set command = command | ((cc >> 3) << 6);
            } else {
                // cells 2 to 10 by insert range and copy range, a digit each
                expr cell   = (0xa97854632 >> (((ic >> 3) *% 3 +% (cc >> 3)) << 2)) & 15;
                set command = command | (cell << 6);
            };
            expr slot            = raw_at[commands_at +% (command << 2)];
            set deref[slot, u32] = deref[slot, u32] +% 1;
            set extra            = extra +% ((COMMANDS[command] >> 48) as i64);
            if[k < count] {
                if[command >= 128] {
                    expr cell            = raw_at[codes_at +% (code << 2)];
                    set deref[cell, u32] = deref[cell, u32] +% 1;
                };
                if[T != u8] {
                    set deref[raw_at[at], u32]      = ((run | (command << RUN_BITS)) & 0xffffffff) as u32;
                    set deref[raw_at[at +% 8], u32] = ((word | code) & 0xffffffff) as u32;
                };
                set p = p +% run +% len;
                if[p > end] { halt; };
            } else {
                set last = command +% 1;
            };
            set k = k +% 1;
        };
        set recent[0] = r0;
        set recent[1] = r1;
        set recent[2] = r2;
        set recent[3] = r3;
    };
    return extra | (last << LAST_SHIFT);
}

// the bytes of v from `at` on, but none from `end` on
// unsafe: all from `at` to `end` must be ours to write
private @unsafe func poke_some[at: i64, v: u64, end: i64] {
    over[k = 0 until 8] {
        if[at +% k < end] { set deref[raw_at[at +% k], u8] = ((v >> ((k * 8) as[truncate, u64])) & 255) as u8; };
    };
}

/*
 * Write what settle made of src[start until end]. A cell is a symbol's code
 * << 8 | its length; `rows` says for each context which 256 of `literals` to
 * use, and is empty if there is one code only. sink must have room for all of
 * it, which the caller works out from the lengths of the codes; and with T u8
 * eight bytes to spare beyond that.
 *
 * At most 7 + 56 bits are held at any time: a command's code and its extra
 * bits, or a distance's, are 15 + 24 and 15 + 23, and three literals 45.
 */
internal func put_commands[T][
    sink: bitsink::BitSink,
    src: slice[u8],
    start: i64,
    end: i64,
    t: slice[u32],
    count: i64,
    last: i64,
    contexts: slice[u8],
    rows: slice[u32],
    literals: slice[u32],
    commands: slice[u32],
    distances: slice[u32],
] {
    if[start < 0 || start >= end || end > (src.len as i64) || count < 0 || count * 3 > (t.len as i64) || last < 0 || last > 704] { halt; };
    if[literals.len < 3072 || commands.len < 704 || distances.len < 64 || sink.data.len < 8 || sink.at < 0] { halt; };
    if[rows.len > 0 && (rows.len < 64 || contexts.len < 512)] { halt; };
    @unsafe {
        expr dst_at      = bitcast[addr[sink.data[0]], i64];
        expr dst_end     = dst_at +% (sink.data.len as i64);
        expr src_at      = bitcast[addr[src[0]], i64];
        expr literals_at = bitcast[addr[literals[0]], i64];
        expr commands_at = bitcast[addr[commands[0]], i64];
        expr codes_at    = bitcast[addr[distances[0]], i64];
        expr facts_at    = bitcast[addr[COMMANDS[0]], i64];
        mut near_at: i64 = 0;
        mut rows_at: i64 = 0;
        if[rows.len > 0] {
            set near_at = bitcast[addr[contexts[0]], i64];
            set rows_at = bitcast[addr[rows[0]], i64];
        };
        mut out     = dst_at +% sink.at;
        mut acc     = sink.acc;
        mut held    = sink.count;
        mut q       = src_at +% start;
        mut at: i64 = 0;
        if[count > 0] { set at = bitcast[addr[t[0]], i64]; };
        mut left = count;
        limit[left > 0 || last > 0] {
            mut run      = src_at +% end -% q;
            mut len: i64 = 2;
            mut command  = last -% 1;
            if[left > 0] {
                expr word   = deref[raw_at[at], u32] as i64;
                set run     = word & ((1 << RUN_BITS) -% 1);
                set command = word >> RUN_BITS;
                set len     = deref[raw_at[at +% 4], u32] as i64;
            };
            expr cell  = deref[raw_at[commands_at +% (command << 2)], u32] as i64;
            expr facts = deref[raw_at[facts_at +% (command << 3)], u64] as[truncate, i64];
            set acc    = acc | (((cell >> 8) as[truncate, u64]) << (held as[truncate, u64]));
            set held   = held +% (cell & 255);
            // the extra bits of both lengths, the literals' first
            expr more = (run -% (facts & 0xffff)) | ((len -% ((facts >> 16) & 0xffff)) << ((facts >> 32) & 255));
            if[held +% (facts >> 48) > 63] {
                if[T == u8] { poke64[out, acc]; } else { poke_some[out, acc, dst_end]; };
                set out  = out +% (held >> 3);
                set acc  = acc >> ((held & ~7) as[truncate, u64]);
                set held = held & 7;
            };
            set acc  = acc | ((more as[truncate, u64]) << (held as[truncate, u64]));
            set held = held +% (facts >> 48);
            if[T == u8] { poke64[out, acc]; } else { poke_some[out, acc, dst_end]; };
            set out  = out +% (held >> 3);
            set acc  = acc >> ((held & ~7) as[truncate, u64]);
            set held = held & 7;

            expr far = q +% run;
            if[rows_at == 0] {
                limit[q < far] {
                    expr c   = deref[raw_at[literals_at +% ((deref[raw_at[q], u8] as i64) << 2)], u32] as i64;
                    set acc  = acc | (((c >> 8) as[truncate, u64]) << (held as[truncate, u64]));
                    set held = held +% (c & 255);
                    set q    = q +% 1;
                    if[held > 48 || q == far] {
                        if[T == u8] { poke64[out, acc]; } else { poke_some[out, acc, dst_end]; };
                        set out  = out +% (held >> 3);
                        set acc  = acc >> ((held & ~7) as[truncate, u64]);
                        set held = held & 7;
                    };
                };
            } elif[run != 0] {
                mut c1: i64 = 0;
                mut c2: i64 = 0;
                if[q > src_at] { set c1 = deref[raw_at[q -% 1], u8] as i64; };
                if[q -% 1 > src_at] { set c2 = deref[raw_at[q -% 2], u8] as i64; };
                limit[q < far] {
                    expr near = (deref[raw_at[near_at +% c1], u8] | deref[raw_at[near_at +% 256 +% c2], u8]) as i64;
                    expr row  = deref[raw_at[rows_at +% (near << 2)], u32] as i64;
                    set c2    = c1;
                    set c1    = deref[raw_at[q], u8] as i64;
                    expr c    = deref[raw_at[literals_at +% ((row +% c1) << 2)], u32] as i64;
                    set acc   = acc | (((c >> 8) as[truncate, u64]) << (held as[truncate, u64]));
                    set held  = held +% (c & 255);
                    set q     = q +% 1;
                    if[held > 48 || q == far] {
                        if[T == u8] { poke64[out, acc]; } else { poke_some[out, acc, dst_end]; };
                        set out  = out +% (held >> 3);
                        set acc  = acc >> ((held & ~7) as[truncate, u64]);
                        set held = held & 7;
                    };
                };
            };
            if[left == 0] { break; };
            set q = q +% len;
            if[command >= 128] {
                expr word = deref[raw_at[at +% 8], u32] as i64;
                expr c    = deref[raw_at[codes_at +% ((word & 63) << 2)], u32] as i64;
                set acc   = acc | (((c >> 8) as[truncate, u64]) << (held as[truncate, u64]));
                set held  = held +% (c & 255);
                if[(word & 63) >= 16] {
                    set acc  = acc | (((word >> 6) as[truncate, u64]) << (held as[truncate, u64]));
                    set held = held +% (((word & 63) -% 14) >> 1);
                };
                if[T == u8] { poke64[out, acc]; } else { poke_some[out, acc, dst_end]; };
                set out  = out +% (held >> 3);
                set acc  = acc >> ((held & ~7) as[truncate, u64]);
                set held = held & 7;
            };
            set at   = at +% 12;
            set left = left -% 1;
        };
        set sink.at    = out -% dst_at;
        set sink.acc   = acc;
        set sink.count = held;
    };
}
