/*
 * std/comp/bzip2/encode — the bzip2 encoder.
 */

mode[functional];

use[std::comp::bzip2];
use[std::comp::error];
use[std::comp::prefix];
use[std::core::integers];
use[if_less, peek64, poke64 from std::comp::wire];

const MIN_WORK: i64 = 16384;

private const SPARE: i64      = 1024; // work beside what a block needs
private const CODE_LIMIT: i64 = 17;   // as in bzip2 itself
private const ROUNDS: i64     = 4;

// The work that lets compress use the full block of a level, or as much of it
// as n bytes fill. Anything from MIN_WORK up will do, with smaller blocks.
func work_len[n: i64, level: i64] return[i64] {
    // the first step makes at most 5 bytes of 4
    expr most = if_less[block_len[level], n + n / 4 + 8];
    return most / 4 * 9 + 16 + SPARE + PAIRS;
}

// the most that n bytes can take, whatever the blocks
func max_compressed_len[n: i64] return[i64] {
    return 1024 + n + n / 3;
}

private func block_len[level: i64] return[i64] {
    return level * BLOCK_UNIT - 19;
}

private store Sink {
    mut data:  mut slice[u8];
    mut at:    i64;
    mut acc:   u64; // bits not stored yet, the first of them highest
    mut count: i64;
    mut full:  bool;

    // append the low n bits of v, 1 <= n <= 32; the bits above them are zero
    op put[self: Sink, v: i64, n: i64] {
        set self.acc = (self.acc << (n as u64)) | (v as u64);
        set self.count += n;
        if[self.count >= 32] {
            set self.count -= 32;
            if[self.at + 4 > (self.data.len as i64)] {
                set self.full = true;
                return;
            };
            expr w = self.acc >> (self.count as u64);
            over[k = 0 until 4] { set self.data[self.at + k] = ((w >> ((24 - k * 8) as u64)) & 255) as u8; };
            set self.at += 4;
        };
    }

    // store what is left, with zeros up to a whole byte
    op finish[self: Sink] {
        if[(self.count & 7) != 0] { self.put[0, 8 - (self.count & 7)]; };
        limit[self.count > 0] {
            set self.count -= 8;
            if[self.at >= (self.data.len as i64)] {
                set self.full = true;
                return;
            };
            set self.data[self.at] = ((self.acc >> (self.count as u64)) & 255) as u8;
            set self.at += 1;
        };
    }
}

private func view_bytes[w: mut slice[u32]] return[mut slice[u8]] {
    @unsafe {
        return view[bitcast[addr[w[0]], ptr[u8]], (w.len as i64) * 4] as mut slice[u8];
    };
}

/*
 * Encode src as a .bz2 file. level is 1 to 9 and sets the size of a block, in
 * 100 kB. work holds MIN_WORK entries or more; blocks are smaller than the
 * level's if it is under work_len[src.len, level]. dst never needs more than
 * max_compressed_len[src.len] bytes.
 */
func compress[src: slice[u8], dst: mut slice[u8], work: mut slice[u32], level: i64] return[i64!error::CompError] {
    if[(work.len as i64) < MIN_WORK] { return Err[error::CompError.ScratchTooSmall]; };
    mut by = level;
    if[by < 1] { set by = 1; };
    if[by > 9] { set by = 9; };
    expr n    = src.len as i64;
    expr most = if_less[block_len[by], ((work.len as i64) - SPARE) / 9 * 4];
    mut block = view_bytes[work[0 until most / 4 + 1]];
    expr used = most / 4 + 1 + most * 2 + ROOM_SPARE;
    mut room  = work[most / 4 + 1 until used];
    // counting pairs of bytes gives the sort a head start; not worth it for
    // a small block, and optional
    mut pairs = work[0 until 0];
    if[n > 16384 && (work.len as i64) - used >= PAIRS] { set pairs = work[used until used + PAIRS]; };

    mut table: array[u32, 2048];
    crc_table[table[..]];
    mut sink = Sink[data = dst, at = 0, acc = 0, count = 0, full = false];
    sink.put[0x425a68, 24];
    sink.put[48 + by, 8];
    mut whole: u32 = 0;
    mut at: i64    = 0;
    limit[at < n] {
        // fill a block, runs of four and more shortened
        expr start   = at;
        mut len: i64 = 0;
        limit[at < n && len + 5 <= most] {
            expr b = src[at];
            if[at + 1 < n && src[at + 1] != b] {
                set block[len] = b;
                set len += 1;
                set at += 1;
                continue;
            };
            mut run: i64 = 1;
            limit[run < 255 && at + run < n && src[at + run] == b] { set run += 1; };
            over[k = 0 until if_less[run, 4]] { set block[len + k] = b; };
            set len += if_less[run, 4];
            if[run >= 4] {
                set block[len] = (run - 4) as u8;
                set len += 1;
            };
            set at += run;
        };
        expr sum  = crc_of[table[..], src[start until at]];
        set whole = combine[whole, sum];
        sink.put[BLOCK_MAGIC >> 24, 24];
        sink.put[BLOCK_MAGIC & 0xffffff, 24];
        sink.put[sum as i64, 32];
        sink.put[0, 1];
        write_block[sink, block[0 until len], room, pairs];
        if[sink.full] { return Err[error::CompError.OutputTooSmall]; };
    };
    sink.put[END_MAGIC >> 24, 24];
    sink.put[END_MAGIC & 0xffffff, 24];
    sink.put[whole as i64, 32];
    sink.finish[];
    if[sink.full] { return Err[error::CompError.OutputTooSmall]; };
    return Ok[sink.at];
}

// a run of zeros in digits 1 and 2 of base two; returns where it ends
private func put_run[symbols: mut slice[u32], at: i64, run: i64, freqs: mut slice[u32]] return[i64] {
    mut left = run;
    mut p    = at;
    limit[left > 0] {
        expr digit     = 1 - (left & 1); // symbol 0 is one, symbol 1 is two
        set symbols[p] = digit as u32;
        set freqs[digit] += 1;
        set p += 1;
        set left = (left - 1 - digit) >> 1;
    };
    return p;
}

// Move b, which is among the first 256 of list, to the front, and those before
// it up by one. Returns where it was. Eight bytes are looked at in a turn.
private func to_front[list: mut slice[u8], b: u8] return[i64] {
    expr _last  = list[263];
    expr every  = (b as u64) *% 0x0101010101010101;
    mut held    = b as u64;
    mut at: i64 = 0;
    @unsafe {
        expr base = bitcast[addr[list[0]], i64];
        limit[at < 256] {
            expr w     = peek64[base +% at];
            expr x     = w ^^ every;
            expr found = (x -% 0x0101010101010101) & ~x & 0x8080808080808080; // the lowest one is right
            expr moved = (w << 8) | held;
            if[found != 0] {
                // the bytes up to b's move, the others stay
                expr mask = found ^^ (found -% 1);
                poke64[base +% at, (moved & mask) | (w & ~mask)];
                return at +% (integers::ctz[found] >> 3);
            };
            poke64[base +% at, moved];
            set held = w >> 56;
            set at   = at +% 8;
        };
    };
    return 255;
}

private func write_block[
    sink: Sink,
    block: slice[u8],
    room: mut slice[u32], // as sort_rotations wants it
    pairs: mut slice[u32],
] {
    expr n      = block.len as i64;
    expr origin = sort_rotations[block, room, pairs];
    expr order  = room[0 until n];
    // one more than a block: its symbols end with a mark
    mut work = room[n until n * 2 + 1];

    mut used: array[bool, 256];
    over[i = 0 until n] { set used[block[i] as i64] = true; };
    mut list: array[u8, 264]; // whole words of it, for to_front
    mut kinds: i64 = 0;
    over[b = 0 until 256] {
        if[used[b]] {
            set list[kinds] = b as u8;
            set kinds += 1;
        };
    };
    expr last = kinds + 1;

    // the last byte of each rotation, as its place in the list
    mut freqs: array[u32, 258];
    mut m: i64     = 0;
    mut zeros: i64 = 0;
    over[i = 0 until n] {
        expr b = ((order[i] >> LAST_SHIFT) & 255) as u8;
        if[list[0] == b] {
            set zeros += 1;
            continue;
        };
        if[zeros > 0] {
            set m     = put_run[work, m, zeros, freqs[..]];
            set zeros = 0;
        };
        expr j      = to_front[list[..], b];
        set work[m] = (j + 1) as u32;
        set freqs[j + 1] += 1;
        set m += 1;
    };
    set m       = put_run[work, m, zeros, freqs[..]];
    set work[m] = last as u32;
    set freqs[last] += 1;
    set m += 1;

    sink.put[origin, 24];
    mut groups: i64 = 0;
    over[b = 0 until 256] { if[used[b]] { set groups = groups | (1 << (15 - (b >> 4))); }; };
    sink.put[groups, 16];
    over[g = 0 until 16] {
        if[(groups & (1 << (15 - g))) != 0] {
            mut members: i64 = 0;
            over[k = 0 until 16] { if[used[g * 16 + k]] { set members = members | (1 << (15 - k)); }; };
            sink.put[members, 16];
        };
    };
    write_symbols[sink, work[0 until m], kinds + 2, freqs[..]];
}

// The codes, which of them each 50 symbols use, and the symbols.
private func write_symbols[sink: Sink, symbols: slice[u32], alphabet: i64, freqs: slice[u32]] {
    expr m         = symbols.len as i64;
    mut codes: i64 = 6;
    if[m < 200] { set codes = 2; } elif[m < 600] { set codes = 3; } elif[m < 1200] { set codes = 4; } elif[m < 2400] { set codes = 5; };
    mut lens: array[u8, 1548]; // 258 a code

    // to begin with, each code is for a part of the alphabet with an equal
    // share of the symbols
    mut left        = m;
    mut from_s: i64 = 0;
    over[c = 0 until codes] {
        expr share   = left / (codes - c);
        mut sum: i64 = 0;
        mut to_s     = from_s;
        limit[to_s < alphabet && (sum < share || to_s == from_s)] {
            set sum += freqs[to_s] as i64;
            set to_s += 1;
        };
        // every other one gives its last symbol back, as bzip2 does
        if[to_s - from_s > 1 && c > 0 && c < codes - 1 && (c & 1) == 1] {
            set to_s -= 1;
            set sum -= freqs[to_s] as i64;
        };
        over[s = 0 until alphabet] {
            set lens[c * MAX_SYMBOLS + s] = 15;
            if[s >= from_s && s < to_s] { set lens[c * MAX_SYMBOLS + s] = 0; };
        };
        set from_s = to_s;
        set left -= sum;
    };

    mut selector: array[u8, 18002];
    mut turns: i64 = 0;
    over[round = 0 until ROUNDS] {
        mut counts: array[u32, 1548];
        // the lengths a symbol has in each code, ten bits apiece: enough for
        // the sum of a turn, at most 50 times 17
        mut all_lens: array[u64, 258];
        over[s = 0 until alphabet] {
            over[c = 0 until codes] {
                set all_lens[s] = all_lens[s] | ((lens[c * MAX_SYMBOLS + s] as u64) << ((c * 10) as u64));
            };
        };
        set turns   = 0;
        mut at: i64 = 0;
        // what a code costs to select: a bit more for each used since
        mut places: array[u8, 6] = [0, 1, 2, 3, 4, 5];
        limit[at < m] {
            expr stop          = if_less[at + TURN, m];
            mut best: i64      = 0;
            mut best_cost: i64 = 1 << 30;
            mut sums: u64      = 0;
            over[k = at until stop] { set sums = sums +% all_lens[symbols[k] as i64]; };
            mut place: i64 = 0;
            over[j = 0 until codes] {
                expr c    = places[j] as i64;
                expr cost = (((sums >> ((c * 10) as u64)) & 1023) as i64) + j;
                if[cost < best_cost] {
                    set best_cost = cost;
                    set best      = c;
                    set place     = j;
                };
            };
            limit[place > 0] {
                set places[place] = places[place - 1];
                set place -= 1;
            };
            set places[0]       = best as u8;
            set selector[turns] = best as u8;
            set turns += 1;
            expr first = best * MAX_SYMBOLS;
            over[k = at until stop] { set counts[first + (symbols[k] as i64)] += 1; };
            set at = stop;
        };
        over[c = 0 until codes] {
            // a decoder expects a length for every symbol
            expr first = c * MAX_SYMBOLS;
            over[s = first until first + alphabet] { if[counts[s] == 0] { set counts[s] = 1; }; };
            prefix::lengths[counts[first until first + alphabet], CODE_LIMIT, lens[first until first + alphabet]];
        };
    };

    sink.put[codes, 3];
    sink.put[turns, 15];
    mut places: array[u8, 6] = [0, 1, 2, 3, 4, 5];
    over[t = 0 until turns] {
        expr v     = selector[t];
        mut j: i64 = 0;
        limit[places[j] != v] { set j += 1; };
        sink.put[(1 << (j + 1)) - 2, j + 1];
        limit[j > 0] {
            set places[j] = places[j - 1];
            set j -= 1;
        };
        set places[0] = v;
    };
    mut bits: array[u32, 1548];
    over[c = 0 until codes] {
        expr first = c * MAX_SYMBOLS;
        prefix::codes[lens[first until first + alphabet], bits[first until first + alphabet]];
        mut l = lens[first] as i64;
        sink.put[l, 5];
        over[s = first until first + alphabet] {
            expr want = lens[s] as i64;
            limit[l < want] {
                sink.put[2, 2];
                set l += 1;
            };
            limit[l > want] {
                sink.put[3, 2];
                set l -= 1;
            };
            sink.put[0, 1];
        };
    };
    mut at: i64 = 0;
    over[t = 0 until turns] {
        expr first = (selector[t] as i64) * MAX_SYMBOLS;
        over[k = at until if_less[at + TURN, m]] {
            expr s = first + (symbols[k] as i64);
            sink.put[bits[s] as i64, lens[s] as i64];
        };
        set at += TURN;
    };
}
