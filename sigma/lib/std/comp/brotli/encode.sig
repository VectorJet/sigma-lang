/*
 * std/comp/brotli/encode — the brotli encoder.
 *
 * Each meta-block has one block type of everything. What the format has over
 * plain Huffman coding is used where it pays: distances are given relative to
 * the last four, and literals get up to MAX_LITERAL_CODES codes, chosen by
 * the two bytes before (above level 1). Words of the static
 * dictionary are not looked for.
 */

mode[functional];

use[std::comp::bitsink];
use[std::comp::brotli];
use[std::comp::error];
use[std::comp::matcher];
use[std::comp::prefix];
use[copy_bytes, if_less from std::comp::wire];
use[std::core::integers];
use[raw_at from std::core::memory];

const META_MAX: i64 = 262144; // plain bytes in a meta-block

private const FIRST_SPLIT: i64 = 8;     // the first level that looks for where to end one
private const SAMPLE: i64      = 32768;
private const PIECE: i64       = 32768; // it looks this often

const MAX_LITERAL_CODES: i64 = 12;

// 64 contexts of 256 counts
const HISTOGRAM_WORK: i64 = 16384;

const DISTANCE_CODES: i64 = 64; // 16 for recent ones, 48 for the rest

// The work that lets compress look back over all of n bytes (at most 16 MiB).
// Anything from MIN_WORK (32768) up will do; less of it means a shorter window.
func work_len[n: i64] return[i64] {
    return HISTOGRAM_WORK + matcher::matcher_work[n, MAX_WINDOW_LOG];
}

// the most that n bytes can take
func max_compressed_len[n: i64] return[i64] {
    return 16 + n + 5 * (n / 65536 + 1);
}

/*
 * Encode src as a brotli stream. work holds MIN_WORK entries or more
 * (work_len says what is worth giving), level is 1 (fast) to 9 (small). dst
 * never needs more than max_compressed_len[src.len] bytes.
 */
func compress[src: slice[u8], dst: mut slice[u8], work: mut slice[u32], level: i64] return[i64!error::CompError] {
    expr n = src.len as i64;
    if[(work.len as i64) < MIN_WORK] { return Err[error::CompError.ScratchTooSmall]; };
    mut histograms = work[0 until HISTOGRAM_WORK];
    mut tables     = work[HISTOGRAM_WORK until work.len as i64];
    matcher::check_input[src, tables]?;
    expr by = matcher::clamp_level[level];
    mut m   = matcher::matcher_new[src, tables, SEARCH[by], MAX_WINDOW_LOG, WINDOW_GAP, META_MAX, 0];

    if[EAGER[by] > 0] { set m.eager = EAGER[by]; };

    mut sink = bitsink::bit_sink[dst, 0];
    if[m.window_log == 16] {
        sink.put[0, 1];
    } elif[m.window_log > 17] {
        sink.put[(1 | ((m.window_log - 17) << 1)) as u64, 4];
    } elif[m.window_log == 17] {
        sink.put[1, 7];
    } else {
        sink.put[(1 | ((m.window_log - 8) << 4)) as u64, 7];
    };
    mut enc        = Encoder[contexts_on = TRIES[by] > 0, tries = TRIES[by], few = FEW[by]];
    set enc.recent = [4, 11, 15, 16];
    over[k = 0 until 3] { set m.recent[k] = enc.recent[k]; };
    enc.look_by[CONTEXT_UTF8];

    mut start: i64 = 0;
    limit[start < n] {
        mut end    = if_less[start + META_LEN[by], n];
        expr count = m.parse[start, end];
        if[(count + 1) * 3 > (m.triples.len as i64)] { set end = m.next; };
        if[by >= FIRST_SPLIT] {
            // the last level also picks what the contexts are, going by the first of it
            if[by == 9] {
                mut some: i64 = 0;
                mut at        = start;
                limit[some < count && at - start < SAMPLE] {
                    set at += (m.triples[some * 3] + m.triples[some * 3 + 1]) as i64;
                    set some += 1;
                };
                if[some == count] { set at = end; };
                enc.choose_mode[src, start, at, m.triples, some, histograms];
            };
            enc.blocks[sink, src, start, end, m.triples, count, histograms, PIECE >> (by - FIRST_SPLIT)];
        } else {
            enc.block[sink, src, start, end, m.triples, count, histograms];
        };
        if[sink.full] { return Err[error::CompError.OutputTooSmall]; };
        set start = end;
    };
    sink.put[3, 2]; // the last meta-block, an empty one
    expr len = sink.align[];
    if[sink.full] { return Err[error::CompError.OutputTooSmall]; };
    return Ok[len];
}

// The header of a meta-block that is not the last.
private func put_length[sink: bitsink::BitSink, n: i64, plain: bool] {
    mut nibbles: i64 = 4;
    limit[(n - 1) >> (nibbles * 4) != 0] { set nibbles += 1; };
    sink.put[((nibbles - 4) << 1) as u64, 3];
    sink.put[(n - 1) as u64, nibbles * 4];
    sink.put[(plain as i64) as u64, 1];
}

private func stored[sink: bitsink::BitSink, src: slice[u8], start: i64, end: i64] {
    put_length[sink, end - start, true];
    expr at = sink.align[];
    if[end - start > (sink.data.len as i64) - at] {
        set sink.full = true;
        return;
    };
    copy_bytes[sink.data, at, src, start, end - start];
    set sink.at = at + end - start;
}

// a prefix code ready for use: bits << 8 | length by symbol
store Code {
    mut cell: array[u32, 704];

    // Give the symbols a code for how often they occur, and write it. Returns
    // how many bits all of them take in it.
    op send[self: Code, sink: bitsink::BitSink, freqs: slice[u32], symbol_bits: i64] return[i64] {
        expr alphabet = freqs.len as i64;
        mut lens: array[u8, 704];
        mut bits: array[u32, 704];
        expr kinds = prefix::lengths[freqs, MAX_CODE_LENGTH, lens[0 until alphabet]];
        prefix::reversed_codes[lens[0 until alphabet], bits[0 until alphabet]];
        if[kinds <= 4] {
            // sent as a list, shortest code first
            mut listed: array[i64, 4];
            mut n: i64 = 0;
            over[l = 1 until 4] {
                over[s = 0 until alphabet] {
                    if[(lens[s] as i64) == l] {
                        set listed[n] = s;
                        set n += 1;
                    };
                };
            };
            if[n == 0] { set n = 1; };
            if[n == 1] { set lens[listed[0]] = 0; };
            sink.put[(1 | ((n - 1) << 2)) as u64, 4];
            over[k = 0 until n] { sink.put[listed[k] as u64, symbol_bits]; };
            if[n == 4] { sink.put[((lens[listed[3]] as i64) - 2) as u64, 1]; };
        } else {
            send_lengths[sink, lens[0 until alphabet]];
        };
        mut total: i64 = 0;
        over[s = 0 until alphabet] {
            set self.cell[s] = (bits[s] << 8) | (lens[s] as u32);
            set total += (freqs[s] as i64) * (lens[s] as i64);
        };
        return total;
    }

    op put[self: Code, sink: bitsink::BitSink, s: i64] {
        expr c = self.cell[s];
        sink.put[(c >> 8) as u64, (c & 255) as i64];
    }
}

// Code lengths as a prefix code of their own, runs shortened (§3.5).
private func send_lengths[sink: bitsink::BitSink, lens: slice[u8]] {
    mut n = lens.len as i64;
    limit[n > 0 && lens[n - 1] == 0] { set n -= 1; };
    mut out: array[u8, 1408]; // code, extra bits, ...
    mut m: i64    = 0;
    mut k: i64    = 0;
    mut last: i64 = 8;
    limit[k < n] {
        expr l       = lens[k] as i64;
        mut run: i64 = 1;
        limit[k + run < n && (lens[k + run] as i64) == l] { set run += 1; };
        set k += run;
        if[l != 0 && l != last] {
            set out[m] = l as u8;
            set m += 2;
            set run -= 1;
            set last = l;
        };
        if[run < 3] {
            over[i = 0 until run] {
                set out[m] = l as u8;
                set m += 2;
            };
            continue;
        };
        // repeats in a row are digits of the run's length, highest first
        mut code: i64  = 16;
        mut width: i64 = 2;
        if[l == 0] {
            set code  = 17;
            set width = 3;
        };
        expr first = m;
        set run -= 3;
        limit {
            set out[m]     = code as u8;
            set out[m + 1] = (run & ((1 << width) - 1)) as u8;
            set m += 2;
            set run = run >> width;
            if[run == 0] { break; };
            set run -= 1;
        };
        mut a = first + 1;
        mut b = m - 1;
        limit[a < b] {
            expr t     = out[a];
            set out[a] = out[b];
            set out[b] = t;
            set a += 2;
            set b -= 2;
        };
    };

    mut freqs: array[u32, 18];
    over[i = 0 until m / 2] { set freqs[out[i * 2] as i64] += 1; };
    mut code_lens: array[u8, 18];
    mut code_bits: array[u32, 18];
    expr kinds = prefix::lengths[freqs[..], 5, code_lens[..]];
    prefix::reversed_codes[code_lens[..], code_bits[..]];
    mut count: i64 = 18;
    if[kinds > 1] {
        limit[code_lens[LENGTH_ORDER[count - 1] as i64] == 0] { set count -= 1; };
    };
    mut skip: i64 = 0;
    if[code_lens[1] == 0 && code_lens[2] == 0] {
        set skip = 2;
        if[code_lens[3] == 0] { set skip = 3; };
    };
    sink.put[skip as u64, 2];
    expr length_code: array[u8, 6]  = [0, 7, 3, 2, 1, 15];
    expr length_width: array[u8, 6] = [2, 4, 3, 2, 2, 4];
    over[i = skip until count] {
        expr l = code_lens[LENGTH_ORDER[i] as i64] as i64;
        sink.put[length_code[l] as u64, length_width[l] as i64];
    };
    if[kinds == 1] { over[i = 0 until 18] { set code_lens[i] = 0; }; };
    over[i = 0 until m / 2] {
        expr c = out[i * 2] as i64;
        sink.put[code_bits[c] as u64, code_lens[c] as i64];
        if[c == 16] { sink.put[out[i * 2 + 1] as u64, 2]; };
        if[c == 17] { sink.put[out[i * 2 + 1] as u64, 3]; };
    };
}

private func high_bit[v: i64] return[i64] {
    return 63 - integers::clz[v as u64];
}

store Encoder {
    contexts_on:       bool;
    mut tries:         i64; // how many contexts to look at one by one
    mut recent:        array[i64, 4];
    mut contexts:      array[u8, 512];
    mut map:           array[u8, 64]; // context -> which literal code
    few:               i64;           // the same where costs are only compared
    mut mode:          i64;           // what the contexts are
    mut last:          i64;           // what settle says of the last command
    mut command_code:  Code;
    mut distance_code: Code;
    mut codes:         i64;              // how many of those
    mut literal_code:  array[u32, 3072]; // MAX_LITERAL_CODES of 256 cells

    /*
     * All of a meta-block of src[start until end] but its commands: count
     * them, choose the codes, and write what comes before them. Returns how
     * many bits the commands take. The triples are settled for put_commands,
     * unless this is only `trying`.
     */
    private op head[
        self: Encoder,
        sink: bitsink::BitSink,
        src: slice[u8],
        start: i64,
        end: i64,
        t: mut slice[u32],
        count: i64,
        h: mut slice[u32],
        trying: bool,
    ] return[i64] {
        put_length[sink, end - start, false];
        sink.put[0, 3]; // one block type of each kind
        sink.put[0, 6]; // no direct distances
        sink.put[self.mode as u64, 2];

        mut command_freqs: array[u32, 704];
        mut distance_freqs: array[u32, 64];
        over[k = 0 until HISTOGRAM_WORK] { set h[k] = 0; };
        mut near = self.contexts[..];
        if[!self.contexts_on] { set near = self.contexts[0 until 0]; };
        mut settled: i64 = 0;
        if[trying] {
            set settled = settle[u8][
                src,
                start,
                end,
                t,
                count,
                self.recent[..],
                near,
                h,
                command_freqs[..],
                distance_freqs[..],
            ];
        } else {
            set settled = settle[u16][
                src,
                start,
                end,
                t,
                count,
                self.recent[..],
                near,
                h,
                command_freqs[..],
                distance_freqs[..],
            ];
        };
        set self.last = settled >> LAST_SHIFT;
        mut bits      = settled & ((1 << LAST_SHIFT) - 1);

        self.choose_codes[h];
        self.send_map[sink];
        sink.put[0, 1]; // one distance code
        mut lits = Code[];
        over[k = 0 until self.codes] {
            set bits += lits.send[sink, h[k * 256 until k * 256 + 256], 8];
            over[s = 0 until 256] { set self.literal_code[k * 256 + s] = lits.cell[s]; };
        };
        set bits += self.command_code.send[sink, command_freqs[..], 10];
        set bits += self.distance_code.send[sink, distance_freqs[..], 6];
        return bits;
    }

    // src[start until end] as one compressed meta-block
    private op meta_block[
        self: Encoder,
        sink: bitsink::BitSink,
        src: slice[u8],
        start: i64,
        end: i64,
        t: mut slice[u32],
        count: i64,
        h: mut slice[u32],
    ] {
        expr bits = self.head[sink, src, start, end, t, count, h, false];
        expr room = (sink.data.len as i64) - sink.at - (bits + sink.count + 7) / 8;
        if[sink.full || room < 0] {
            set sink.full = true;
            return;
        };
        mut rows: array[u32, 64];
        over[c = 0 until 64] { set rows[c] = (self.map[c] as u32) * 256; };
        mut used = rows[..];
        if[self.codes == 1] { set used = rows[0 until 0]; };
        expr near   = self.contexts[..];
        expr lits   = self.literal_code[..];
        expr orders = self.command_code.cell[..];
        expr ways   = self.distance_code.cell[..];
        if[room >= 8] {
            put_commands[u8][sink, src, start, end, t, count, self.last, near, used, lits, orders, ways];
        } else {
            put_commands[u16][sink, src, start, end, t, count, self.last, near, used, lits, orders, ways];
        };
    }

    // The same, or stored if that is shorter.
    op block[
        self: Encoder,
        sink: bitsink::BitSink,
        src: slice[u8],
        start: i64,
        end: i64,
        t: mut slice[u32],
        count: i64,
        h: mut slice[u32],
    ] {
        if[sink.full] { return; }; // one before it did not fit, which must not be forgotten
        // kept in case the meta-block turns out larger than what it holds
        expr mark   = sink.at;
        expr acc    = sink.acc;
        expr bits   = sink.count;
        expr recent = self.recent;
        self.meta_block[sink, src, start, end, t, count, h];
        if[sink.full || sink.at - mark > end - start + 4] {
            set sink.at     = mark;
            set sink.acc    = acc;
            set sink.count  = bits;
            set sink.full   = false;
            set self.recent = recent;
            stored[sink, src, start, end];
        };
    }

    // Tell literals apart by one of the four kinds of context.
    op look_by[self: Encoder, how: i64] {
        if[how == self.mode && self.contexts[1] + self.contexts[255] > 0] { return; };
        set self.mode = how;
        fill_contexts[how, self.contexts[..]];
    }

    // Take the kind of context that makes src[start until end] shortest.
    op choose_mode[
        self: Encoder,
        src: slice[u8],
        start: i64,
        end: i64,
        t: mut slice[u32],
        count: i64,
        h: mut slice[u32],
    ] {
        expr recent    = self.recent;
        mut best       = CONTEXT_UTF8;
        mut least: i64 = 0;
        over[how = 0 until 4] {
            self.look_by[how];
            expr cost       = self.cost_of[src, start, end, t, count, h];
            set self.recent = recent;
            if[how == 0 || cost < least] {
                set least = cost;
                set best  = how;
            };
        };
        self.look_by[best];
    }

    // How many bits it takes as a meta-block.
    private op cost_of[
        self: Encoder,
        src: slice[u8],
        start: i64,
        end: i64,
        t: mut slice[u32],
        count: i64,
        h: mut slice[u32],
    ] return[i64] {
        mut heads: array[u8, 8192];
        mut sink       = bitsink::bit_sink[heads[..], 0];
        expr tries     = self.tries;
        set self.tries = if_less[tries, self.few]; // less exact, but much less to do
        expr bits      = self.head[sink, src, start, end, t, count, h, true];
        set self.tries = tries;
        return if_less[bits + sink.at * 8 + sink.count, (end - start + 4) * 8];
    }

    /*
     * src[start until end] as one meta-block or several, whatever is shorter:
     * piece after piece of about `most` bytes is added to the one before unless both take less
     * apart, each with codes of its own.
     */
    op blocks[
        self: Encoder,
        sink: bitsink::BitSink,
        src: slice[u8],
        start: i64,
        end: i64,
        t: mut slice[u32],
        count: i64,
        h: mut slice[u32],
        most: i64,
    ] {
        mut first        = start; // of the block so far, that reaches to `at`
        mut first_k: i64 = 0;
        mut at           = start;
        mut k: i64       = 0;
        mut cost: i64    = 0;
        mut before       = self.recent;
        limit[at < end] {
            // the next piece ends with a match
            expr piece   = at;
            expr piece_k = k;
            limit[k < count && at - piece < most] {
                set at += (t[k * 3] + t[k * 3 + 1]) as i64;
                set k += 1;
            };
            if[k == count] { set at = end; };
            expr alone = self.cost_of[src, piece, at, t[piece_k * 3 until k * 3], k - piece_k, h];
            if[piece == start] {
                set cost = alone;
                continue;
            };
            expr after      = self.recent;
            set self.recent = before;
            expr joined     = self.cost_of[src, first, at, t[first_k * 3 until k * 3], k - first_k, h];
            if[joined <= cost + alone] {
                set cost = joined;
                continue;
            };
            set self.recent = before;
            self.block[sink, src, first, piece, t[first_k * 3 until piece_k * 3], piece_k - first_k, h];
            set before      = self.recent; // not the same if it was stored
            set self.recent = after;
            set first       = piece;
            set first_k     = piece_k;
            set cost        = alone;
        };
        set self.recent = before;
        self.block[sink, src, first, end, t[first_k * 3 until count * 3], count - first_k, h];
    }

    /*
     * Group the contexts, so that few codes do nearly as well as 64 would.
     * The pair whose counts cost least to pool goes first, for as long as
     * that costs less than sending a code, or there are too many. The counts
     * of the groups end up at the front of h.
     */
    private op choose_codes[self: Encoder, h: mut slice[u32]] {
        over[c = 0 until 64] { set self.map[c] = 0; };
        set self.codes = 1;
        if[!self.contexts_on] { return; };
        mut cost: array[i64, 64];
        mut alive: array[u8, 64];
        mut group: array[u8, 64];
        mut pair: array[i64, 64];  // the best partner after each group ...
        mut worth: array[i64, 64]; // ... and what joining it costs
        mut n: i64 = 0;
        mut sums   = Sums[];
        over[f = 1 until 1024] { set sums.small[f] = (f * log2_scaled[f]) as u32; };
        // the empty contexts go first, and those with few literals into one
        mut few: i64  = 0;
        mut rest: i64 = 0 - 1;
        if[self.tries < 64] {
            mut sizes: array[i64, 64];
            over[c = 0 until 64] { over[s = 0 until 256] { set sizes[c] += h[c * 256 + s] as i64; }; };
            limit {
                mut kept: i64 = 0;
                mut next: i64 = META_MAX;
                over[c = 0 until 64] {
                    if[sizes[c] > few] {
                        set kept += 1;
                        if[sizes[c] < next] { set next = sizes[c]; };
                    };
                };
                if[kept < self.tries] { break; };
                set few = next;
            };
            over[c = 0 until 64] {
                if[sizes[c] > 0 && sizes[c] <= few] {
                    if[rest < 0] {
                        set rest = c;
                    } else {
                        over[s = 0 until 256] {
                            set h[rest * 256 + s] += h[c * 256 + s];
                            set h[c * 256 + s] = 0;
                        };
                        set group[c] = 254;
                    };
                };
            };
        };
        over[c = 0 until 64] {
            if[group[c] != 254] {
                set group[c] = 255;
                if[n != c] { over[s = 0 until 256] { set h[n * 256 + s] = h[c * 256 + s]; }; };
                sums.count[h, n];
                if[sums.total[n] > 0] {
                    set group[c] = n as u8;
                    set cost[n]  = sums.cost[n];
                    set alive[n] = 1;
                    set n += 1;
                };
            };
        };
        over[c = 0 until 64] { if[group[c] == 254] { set group[c] = group[rest]; }; };
        if[n < 2] {
            return;
        };
        expr first_n = n;
        over[a = 0 until first_n] { sums.best_partner[h, a, first_n, alive[..], cost[..], pair[..], worth[..]]; };
        limit[n > 1] {
            mut a: i64 = 0 - 1;
            over[g = 0 until first_n] {
                if[alive[g] != 0 && pair[g] >= 0 && (a < 0 || worth[g] < worth[a])] { set a = g; };
            };
            if[a < 0 || (worth[a] > 0 && n <= MAX_LITERAL_CODES)] { break; };
            expr b = pair[a];
            over[s = 0 until 256] { set h[a * 256 + s] += h[b * 256 + s]; };
            sums.count[h, a];
            set cost[a]  = sums.cost[a];
            set alive[b] = 0;
            over[c = 0 until 64] { if[(group[c] as i64) == b] { set group[c] = a as u8; }; };
            set n -= 1;
            over[g = 0 until first_n] {
                if[alive[g] != 0] {
                    if[g == a || pair[g] == a || pair[g] == b] {
                        sums.best_partner[h, g, first_n, alive[..], cost[..], pair[..], worth[..]];
                    } elif[g < a] {
                        expr w = sums.joined[h, g, a] - cost[g] - cost[a];
                        if[pair[g] < 0 || w < worth[g]] {
                            set pair[g]  = a;
                            set worth[g] = w;
                        };
                    };
                };
            };
        };
        // number the groups left
        mut name: array[u8, 64];
        mut k: i64 = 0;
        over[g = 0 until first_n] {
            if[alive[g] != 0] {
                set name[g] = k as u8;
                if[k != g] { over[s = 0 until 256] { set h[k * 256 + s] = h[g * 256 + s]; }; };
                set k += 1;
            };
        };
        set self.codes = k;
        over[c = 0 until 64] {
            if[group[c] != 255] { set self.map[c] = name[group[c] as i64]; };
        };
    }

    // which code each context uses (§7.3)
    private op send_map[self: Encoder, sink: bitsink::BitSink] {
        if[self.codes == 1] {
            sink.put[0, 1];
            return;
        };
        expr v    = self.codes - 1;
        expr bits = high_bit[v];
        sink.put[1, 1];
        sink.put[bits as u64, 3];
        sink.put[(v - (1 << bits)) as u64, bits];
        sink.put[0, 1]; // no runs of zeros
        mut freqs: array[u32, 12];
        over[c = 0 until 64] { set freqs[self.map[c] as i64] += 1; };
        mut width: i64 = 0;
        limit[(1 << width) < self.codes] { set width += 1; };
        mut code = Code[];
        code.send[sink, freqs[0 until self.codes], width];
        over[c = 0 until 64] { code.put[sink, self.map[c] as i64]; };
        sink.put[0, 1]; // no move to front
    }
}

/*
 * What it takes to tell the cost of a group of literals, and of two of them
 * as one: how many there are, how many kinds, a bit for each of those, and
 * the sum of f log2 f over how often each occurs. For two groups only what
 * they both have needs another look.
 */
store Sums {
    mut total: array[i64, 64];
    mut kinds: array[i64, 64];
    mut sum:   array[i64, 64];
    mut has:   array[u64, 256];  // four words a group
    mut small: array[u32, 1024]; // f log2 f

    private op weight[self: Sums, f: i64] return[i64] {
        if[f < 1024] { return self.small[f] as i64; };
        return f * log2_scaled[f];
    }

    op count[self: Sums, h: slice[u32], g: i64] {
        mut total: i64 = 0;
        mut kinds: i64 = 0;
        mut sum: i64   = 0;
        over[w = 0 until 4] {
            mut bits: u64 = 0;
            over[s = 0 until 64] {
                expr f = h[g * 256 + w * 64 + s] as i64;
                if[f != 0] {
                    set total += f;
                    set kinds += 1;
                    set sum += self.weight[f];
                    set bits = bits | ((1 as u64) << (s as u64));
                };
            };
            set self.has[g * 4 + w] = bits;
        };
        set self.total[g] = total;
        set self.kinds[g] = kinds;
        set self.sum[g]   = sum;
    }

    // What the literals of group g would take with a code of their own, that
    // code included, in 256ths of a bit.
    op cost[self: Sums, g: i64] return[i64] {
        expr total = self.total[g];
        return total * log2_scaled[total] - self.sum[g] + (12 + self.kinds[g] * 5) * 256;
    }

    // what those of groups a and b would take with one
    op joined[self: Sums, h: slice[u32], a: i64, b: i64] return[i64] {
        if[(a | b) < 0 || a > 63 || b > 63 || h.len < 16384] { halt; };
        mut kinds = self.kinds[a] + self.kinds[b];
        mut sum   = self.sum[a] + self.sum[b];
        // in raw loads: this is most of what choosing the codes takes
        @unsafe {
            expr a_at     = bitcast[addr[h[a * 256]], i64];
            expr b_at     = bitcast[addr[h[b * 256]], i64];
            expr small_at = bitcast[addr[self.small[0]], i64];
            over[w = 0 until 4] {
                mut both = self.has[a * 4 + w] & self.has[b * 4 + w];
                limit[both != 0] {
                    expr s    = (w *% 64 +% integers::ctz[both]) << 2;
                    set both  = both & (both -% 1);
                    set kinds = kinds -% 1;
                    expr x    = deref[raw_at[a_at +% s], u32] as i64;
                    expr y    = deref[raw_at[b_at +% s], u32] as i64;
                    if[x +% y < 1024] {
                        set sum = sum +% (deref[raw_at[small_at +% ((x +% y) << 2)], u32] as i64) -%
                            (deref[raw_at[small_at +% (x << 2)], u32] as i64) -%
                            (deref[raw_at[small_at +% (y << 2)], u32] as i64);
                    } else {
                        set sum += self.weight[x + y] - self.weight[x] - self.weight[y];
                    };
                };
            };
        };
        expr total = self.total[a] + self.total[b];
        return total * log2_scaled[total] - sum + (12 + kinds * 5) * 256;
    }

    op best_partner[
        self: Sums,
        h: slice[u32],
        a: i64,
        n: i64,
        alive: slice[u8],
        cost: slice[i64],
        pair: mut slice[i64],
        worth: mut slice[i64],
    ] {
        set pair[a]  = 0 - 1;
        set worth[a] = 0;
        over[b = a + 1 until n] {
            if[alive[b] != 0] {
                expr w = self.joined[h, a, b] - cost[a] - cost[b];
                if[pair[a] < 0 || w < worth[a]] {
                    set pair[a]  = b;
                    set worth[a] = w;
                };
            };
        };
    }
}

// 256 * log2(v), near enough to compare costs
private func log2_scaled[v: i64] return[i64] {
    expr h = high_bit[v];
    expr f = ((v << 16) >> h) - 65536; // the fraction, of 65536
    return h * 256 + ((f + ((f * (65536 - f)) >> 16) * 22 / 64) >> 8);
}
