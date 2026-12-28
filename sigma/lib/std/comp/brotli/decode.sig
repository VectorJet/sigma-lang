/*
 * std/comp/brotli/decode — the brotli decoder (RFC 7932).
 *
 * The destination is the history window. A meta-block may bring hundreds of
 * prefix codes of any size, and their lookup tables, with the two context
 * maps, are what the caller's work is for.
 */

mode[functional];

use[std::comp::brotli];
use[std::comp::error];
use[UNALIGNED, copy_bytes, copy_match, copy_near, if_less, load64, peek64 from std::comp::wire];
use[raw_at from std::core::memory];

// The context maps, then room for the tables of an everyday stream.
const MIN_WORK: i64 = 32768;
// No stream needs more: 256 codes of each of the three kinds at their worst.
const DECODE_WORK: i64 = 691200;

private const LITERAL_MAP: i64  = 0;     // 64 contexts for each of 256 block types
private const DISTANCE_MAP: i64 = 16384; // 4 contexts for each
private const TABLES: i64       = 17408;

private const ROOT: i64 = 8; // bits looked up at once; longer codes take two steps

private const NO_LIMIT: i64 = 1 << 40;

private const FAR_CODES: i64 = 520; // the most there are
private const CODE_BASE: u64 = 0xffffffff;

// see build_table
private const AFTER: i64       = 48;
private const CELL_BITS: i64   = 18;
private const CELL_SYMBOL: i64 = 1023;

store Decoder {
    src:        slice[u8];
    end:        i64; // src in bits
    mut bit_at: i64;
    mut work:   mut slice[u32];
    mut free:   i64; // the first unused entry of work

    // the next bits, the first of them lowest; 57 or more, zeros past the end
    op peek[self: Decoder] return[u64] {
        expr at = self.bit_at >> 3;
        if[at + 8 <= (self.src.len as i64)] {
            return load64[self.src, at] >> ((self.bit_at & 7) as u64);
        };
        mut w: u64 = 0;
        over[k = 0 until 8] {
            if[at + k < (self.src.len as i64)] {
                set w = w | ((self.src[at + k] as u64) << ((k * 8) as u64));
            };
        };
        return w >> ((self.bit_at & 7) as u64);
    }

    // The next n bits, n <= 32. Reading past the end gives zeros, which the
    // callers find out about by checking overrun[] at their next stop.
    op take_bits[self: Decoder, n: i64] return[i64] {
        expr v = self.peek[] & ((1 << (n as u64)) - 1);
        set self.bit_at += n;
        return v as i64;
    }

    op overrun[self: Decoder] return[bool] {
        return self.bit_at > self.end;
    }

    // One symbol of the code whose table is at `table`.
    op symbol[self: Decoder, table: i64] return[i64] {
        expr w = self.peek[];
        mut c  = self.work[table + ((w & 255) as i64)] as i64;
        if[(c & 255) > ROOT] {
            expr more = (c & 255) - ROOT;
            set c     = self.work[table + (c >> 8) + (((w >> 8) as i64) & ((1 << more) - 1))] as i64;
        };
        set self.bit_at += c & 255;
        return c >> 8;
    }

    // 1 to 256, in 1 to 11 bits
    op small_count[self: Decoder] return[i64] {
        if[self.take_bits[1] == 0] { return 1; };
        expr n = self.take_bits[3];
        return (1 << n) + 1 + self.take_bits[n];
    }

    // skip to a byte boundary; what is skipped has to be zeros
    op align[self: Decoder] return[bool] {
        return self.take_bits[(8 - (self.bit_at & 7)) & 7] == 0;
    }

    /*
     * Build the lookup table for a code from its lengths, after all others.
     * A cell is symbol << 8 | length, or where the second step's cells are
     * and ROOT plus how many bits choose among them. Returns where it is.
     * The symbols of commands and distances have bits of their own after
     * them, `after` >> AFTER of them or none if it is empty; the cells of
     * these codes have length and that together above bit CELL_BITS.
     */
    private op build_table[self: Decoder, lengths: slice[u8], after: slice[u64]] return[i64!error::CompError] {
        expr table = self.free;
        expr cells = 1 << ROOT;
        if[table + cells > (self.work.len as i64)] { return Err[error::CompError.ScratchTooSmall]; };
        mut next: array[i64, 17];
        mut kinds: i64 = 0;
        mut only: i64  = 0;
        over[s = 0 until lengths.len as i64] {
            if[lengths[s] != 0] {
                set next[(lengths[s] as i64) + 1] += 1;
                set kinds += 1;
                set only = s;
            };
        };
        set self.free = table + cells;
        if[kinds < 2] {
            // one symbol, no bits
            mut cell = only << 8;
            if[after.len > 0] { set cell = cell | ((after[only] >> AFTER) << CELL_BITS) as i64; };
            over[k = 0 until cells] { set self.work[table + k] = cell as u32; };
            return Ok[table];
        };
        // next[l]: the first code of length l. Codes too many for their
        // lengths are refused, so that each is below 2^l.
        expr counts   = next;
        mut code: i64 = 0;
        over[l = 1 until 16] {
            set code    = (code + next[l]) << 1;
            set next[l] = code;
            if[code + counts[l + 1] > 1 << l] { return Err[error::CompError.CorruptData]; };
        };
        // how long the longest code behind each root cell is
        mut long: i64 = 0; // codes that do not fit in the root
        over[l = ROOT + 1 until 16] { set long += counts[l + 1]; };
        mut longest: array[u8, 256];
        if[long > 0] {
            mut first = next;
            over[s = 0 until lengths.len as i64] {
                expr l = lengths[s] as i64;
                if[l > ROOT] {
                    expr root = reverse[(first[l] >> (l - ROOT)) & 255, ROOT];
                    if[l > (longest[root] as i64)] { set longest[root] = l as u8; };
                    set first[l] += 1;
                };
            };
            over[root = 0 until cells] {
                if[longest[root] != 0] {
                    expr more = (longest[root] as i64) - ROOT;
                    if[self.free + (1 << more) > (self.work.len as i64)] {
                        return Err[error::CompError.ScratchTooSmall];
                    };
                    set self.work[table + root] = (((self.free - table) << 8) | (ROOT + more)) as u32;
                    set self.free += 1 << more;
                };
            };
        };
        @unsafe {
            // cells of the root, or of the 2^more that were set aside above
            expr table_at = bitcast[addr[self.work[table]], i64];
            over[s = 0 until lengths.len as i64] {
                expr l = lengths[s] as i64;
                if[l == 0] { continue; };
                expr rev    = reverse[next[l], l];
                set next[l] = next[l] +% 1;
                mut all     = (s << 8) | l;
                if[after.len > 0] { set all = all | ((l +% ((after[s] >> AFTER) as[truncate, i64])) << CELL_BITS); };
                expr cell = (all & 0xffffffff) as u32;
                mut at    = table_at +% (rev << 2);
                mut stop  = table_at +% (cells << 2);
                mut step  = 4 << l;
                if[l > ROOT] {
                    expr root = rev & 255;
                    expr more = (longest[root] as i64) -% ROOT;
                    expr base = table_at +% ((deref[raw_at[table_at +% (root << 2)], u32] >> 8) as i64 << 2);
                    set at    = base +% ((rev >> ROOT) << 2);
                    set stop  = base +% (4 << more);
                    set step  = 4 << (l -% ROOT);
                };
                limit[at < stop] {
                    set deref[raw_at[at], u32] = cell;
                    set at                     = at +% step;
                };
            };
        };
        return Ok[table];
    }

    // Read a prefix code over `alphabet` symbols (§3.4, §3.5); returns where
    // its table is. For `after` see build_table.
    op read_code[self: Decoder, alphabet: i64, after: slice[u64]] return[i64!error::CompError] {
        mut lengths: array[u8, 1200];
        expr skip = self.take_bits[2];
        if[skip == 1] {
            self.simple_code[alphabet, lengths[..]]?;
            expr simple = self.build_table[lengths[0 until alphabet], after]?;
            return Ok[simple];
        };

        mut code_lengths: array[u8, 18];
        mut space: i64 = 32;
        mut kinds: i64 = 0;
        mut k          = skip;
        limit[k < 18 && space > 0] {
            // these lengths have a fixed code: 00 0, 01 4, 10 3, 011 2, 0111 1, 1111 5
            expr w     = (self.peek[] & 15) as i64;
            mut l: i64 = 0;
            mut n: i64 = 2;
            if[(w & 3) == 1] {
                set l = 4;
            } elif[(w & 3) == 2] {
                set l = 3;
            } elif[(w & 3) == 3] {
                if[(w & 4) == 0] {
                    set l = 2;
                    set n = 3;
                } else {
                    set l = 1 + (w >> 3) * 4;
                    set n = 4;
                };
            };
            set self.bit_at += n;
            set code_lengths[LENGTH_ORDER[k] as i64] = l as u8;
            if[l != 0] {
                set space -= 32 >> l;
                set kinds += 1;
            };
            set k += 1;
        };
        if[space < 0 || (space > 0 && kinds != 1)] { return Err[error::CompError.CorruptData]; };

        // the table of the code length code is only needed here
        expr mark       = self.free;
        expr table      = self.build_table[code_lengths[..], COMMANDS[0 until 0]]?;
        mut s: i64      = 0;
        mut last: i64   = 8; // what code 16 repeats
        mut repeat: i64 = 0;
        mut zeros       = false;
        set space       = 32768;
        limit[s < alphabet && space > 0] {
            expr c = self.symbol[table];
            if[c < 16] {
                set lengths[s] = c as u8;
                set s += 1;
                set repeat = 0;
                if[c != 0] {
                    set last = c;
                    set space -= 32768 >> c;
                };
            } else {
                // a repeat right after one of its kind multiplies it
                expr is_zeros = c == 17;
                expr bits     = 2 + (is_zeros as i64);
                if[is_zeros != zeros] { set repeat = 0; };
                set zeros   = is_zeros;
                expr before = repeat;
                if[repeat > 0] { set repeat = (repeat - 2) << bits; };
                set repeat += self.take_bits[bits] + 3;
                expr more = repeat - before;
                if[more > alphabet - s] { return Err[error::CompError.CorruptData]; };
                if[!is_zeros] {
                    over[i = s until s + more] { set lengths[i] = last as u8; };
                    set space -= more << (15 - last);
                };
                set s += more;
            };
            if[self.overrun[]] { return Err[error::CompError.Truncated]; };
        };
        if[space != 0] { return Err[error::CompError.CorruptData]; };
        set self.free = mark;
        expr built    = self.build_table[lengths[0 until alphabet], after]?;
        return Ok[built];
    }

    private op simple_code[self: Decoder, alphabet: i64, lengths: mut slice[u8]] return[bool!error::CompError] {
        expr n        = self.take_bits[2] + 1;
        mut bits: i64 = 0;
        limit[(1 << bits) < alphabet] { set bits += 1; };
        mut symbols: array[i64, 4];
        over[k = 0 until n] {
            set symbols[k] = self.take_bits[bits];
            if[symbols[k] >= alphabet] { return Err[error::CompError.CorruptData]; };
            over[j = 0 until k] {
                if[symbols[j] == symbols[k]] { return Err[error::CompError.CorruptData]; };
            };
        };
        mut deep: i64 = 0;
        if[n == 4] { set deep = self.take_bits[1]; };
        over[k = 0 until n] {
            mut l = n / 2 + (n & 1); // 1, 1, 2, 2 for 1 to 4 symbols
            if[(n == 3 || deep == 1) && k == 0] { set l = 1; };
            if[deep == 1 && k > 1] { set l = 3; };
            set lengths[symbols[k]] = l as u8;
        };
        return Ok[true];
    }

    // Read a context map of n entries into work at `at` (§7.3); returns how
    // many codes it chooses from.
    op read_map[self: Decoder, at: i64, n: i64] return[i64!error::CompError] {
        expr codes = self.small_count[];
        over[k = 0 until n] { set self.work[at + k] = 0; };
        if[codes == 1] { return Ok[codes]; };
        mut runs: i64 = 0;
        if[self.take_bits[1] == 1] { set runs = self.take_bits[4] + 1; };
        expr mark  = self.free;
        expr table = self.read_code[codes + runs, COMMANDS[0 until 0]]?;
        mut k: i64 = 0;
        limit[k < n] {
            expr c = self.symbol[table];
            if[c == 0 || c > runs] {
                if[c > 0] { set self.work[at + k] = (c - runs) as u32; };
                set k += 1;
            } else {
                expr zeros = (1 << c) + self.take_bits[c];
                if[zeros > n - k] { return Err[error::CompError.CorruptData]; };
                set k += zeros;
            };
            if[self.overrun[]] { return Err[error::CompError.Truncated]; };
        };
        set self.free = mark;
        if[self.take_bits[1] == 1] {
            // entries are places in a list, each moving to its front when used
            mut list: array[u8, 256];
            over[i = 0 until 256] { set list[i] = i as u8; };
            over[i = 0 until n] {
                mut place = self.work[at + i] as i64;
                expr v    = list[place];
                limit[place > 0] {
                    set list[place] = list[place - 1];
                    set place -= 1;
                };
                set list[0]           = v;
                set self.work[at + i] = v as u32;
            };
        };
        return Ok[codes];
    }

    op read_blocks[self: Decoder, b: Blocks] return[bool!error::CompError] {
        set b.types    = self.small_count[];
        set b.current  = 0;
        set b.previous = 1;
        set b.left     = NO_LIMIT;
        if[b.types > 1] {
            set b.type_table  = self.read_code[b.types + 2, COMMANDS[0 until 0]]?;
            set b.count_table = self.read_code[COUNT_CODES, COMMANDS[0 until 0]]?;
            set b.left        = self.read_block_count[b.count_table];
        };
        return Ok[true];
    }

    private op read_block_count[self: Decoder, table: i64] return[i64] {
        expr c = self.symbol[table];
        return (COUNT_BASE[c] as i64) + self.take_bits[COUNT_BITS[c] as i64];
    }

    // a block has run out: on to the next, which may be of another type
    op next_block[self: Decoder, b: Blocks] {
        expr c = self.symbol[b.type_table];
        mut t  = c - 2;
        if[c == 0] {
            set t = b.previous;
        } elif[c == 1] {
            set t = b.current + 1;
            if[t == b.types] { set t = 0; };
        };
        set b.previous = b.current;
        set b.current  = t;
        set b.left     = self.read_block_count[b.count_table];
    }
}

// the block types of literals, commands or distances
store Blocks {
    mut types:       i64;
    mut type_table:  i64;
    mut count_table: i64;
    mut current:     i64;
    mut previous:    i64;
    mut left:        i64; // symbols until the block ends
}

private func blocks_new[] return[Blocks] {
    return Blocks[types = 1, type_table = 0, count_table = 0, current = 0, previous = 1, left = 0];
}

// the lowest `bits` bits of v, 16 at most, last to first
private isolated func reverse[v: i64, bits: i64] return[i64] {
    mut r = ((v & 0x5555) << 1) | ((v >> 1) & 0x5555);
    set r = ((r & 0x3333) << 2) | ((r >> 2) & 0x3333);
    set r = ((r & 0x0f0f) << 4) | ((r >> 4) & 0x0f0f);
    set r = ((r & 0x00ff) << 8) | ((r >> 8) & 0x00ff);
    return r >> (16 - bits);
}

/*
 * Decode a whole brotli stream. dst has to hold all of the output. work holds
 * MIN_WORK entries or more; ScratchTooSmall means the stream has more codes
 * than fit, and DECODE_WORK is enough for any. Returns the bytes written.
 */
func decompress[src: slice[u8], dst: mut slice[u8], work: mut slice[u32]] return[i64!error::CompError] {
    if[(work.len as i64) < MIN_WORK] { return Err[error::CompError.ScratchTooSmall]; };
    if[src.len == 0] { return Err[error::CompError.Truncated]; };
    mut d = Decoder[src = src, end = (src.len as i64) * 8, bit_at = 0, work = work, free = TABLES];

    mut log: i64 = 16;
    if[d.take_bits[1] == 1] {
        expr n  = d.take_bits[3];
        set log = 17 + n;
        if[n == 0] {
            expr m  = d.take_bits[3];
            set log = 8 + m;
            // 1 is taken by an extension with larger windows
            if[m == 1] { return Err[error::CompError.UnsupportedVersion]; };
            if[m == 0] { set log = 17; };
        };
    };
    expr window = (1 << log) - WINDOW_GAP;

    mut recent: array[i64, 4] = [4, 11, 15, 16];
    mut at: i64               = 0;
    mut last                  = false;
    limit[!last] {
        set last = d.take_bits[1] == 1;
        if[last && d.take_bits[1] == 1] { break; };
        expr nibbles = d.take_bits[2] + 4;
        if[nibbles == 7] {
            // metadata, for someone else
            if[d.take_bits[1] != 0] { return Err[error::CompError.CorruptData]; };
            expr bytes   = d.take_bits[2];
            mut len: i64 = 0;
            if[bytes > 0] {
                set len = d.take_bits[bytes * 8] + 1;
                if[bytes > 1 && len <= 1 << (bytes * 8 - 8)] { return Err[error::CompError.CorruptData]; };
            };
            if[!d.align[]] { return Err[error::CompError.CorruptData]; };
            set d.bit_at += len * 8;
            if[d.overrun[]] { return Err[error::CompError.Truncated]; };
            continue;
        };
        expr len = d.take_bits[nibbles * 4] + 1;
        if[nibbles > 4 && len <= 1 << (nibbles * 4 - 4)] { return Err[error::CompError.CorruptData]; };
        if[d.overrun[]] { return Err[error::CompError.Truncated]; };
        if[len > (dst.len as i64) - at] { return Err[error::CompError.OutputTooSmall]; };
        if[!last && d.take_bits[1] == 1] {
            if[!d.align[]] { return Err[error::CompError.CorruptData]; };
            if[len * 8 > d.end - d.bit_at] { return Err[error::CompError.Truncated]; };
            copy_bytes[dst, at, src, d.bit_at >> 3, len];
            set d.bit_at += len * 8;
        } else {
            meta_block[d, dst, at, len, window, recent[..]]?;
        };
        set at += len;
    };
    if[d.overrun[]] { return Err[error::CompError.Truncated]; };
    if[!d.align[] || d.bit_at != d.end] { return Err[error::CompError.CorruptData]; };
    return Ok[at];
}

// the codes in force, and what does not change within a meta-block
private store Codes {
    mut map:         i64;        // where in work the 64 contexts of the literals are
    mut same_code:   bool;       // whether they all have the same code
    mut commands_at: i64;        // the table of the commands' code
    postfix:         i64;
    far:             slice[u64]; // see fill_far
    window:          i64;
    end:             i64;        // of the meta-block, in dst
}

/*
 * Do whole commands for as long as they are plain ones: no block ends in
 * them, the copy is not a dictionary word, and nothing they touch is near an
 * edge. It stops before the first that is not, or is wrong, and leaves that
 * to meta_block: all it may have done of it is to write bytes that will be
 * written again. Returns where the output is.
 *
 * Nothing is called in here and everything is an address, so that it stays in
 * registers. What the raw loads and stores rest on:
 *   - a load of bits gives 57 or more. A command takes at most 63 bits before
 *     its literals, 15 for each of them and 39 after, and its first check is
 *     that 16 a literal and 320 more are left in src;
 *   - build_table made the tables, so what a cell points at is in work; the
 *     maps hold such tables, and contexts are below 64;
 *   - a command symbol is below 704, the size of its alphabet, and one of a
 *     distance below FAR_CODES;
 *   - insert + copy end inside the meta-block, and 32 bytes before the end of
 *     dst: a copy writes at most 24 bytes from its start or 15 past its end;
 *   - a copy begins at or after the start of dst.
 */
private func commands_inside[
    d: Decoder,
    now: Codes,
    literals: Blocks,
    commands: Blocks,
    distances: Blocks,
    contexts: slice[u8],
    recent: mut slice[i64],
    dst: mut slice[u8],
    at: i64,
] return[i64] {
    if[at < 2 || now.end > (dst.len as i64) || d.bit_at < 0 || d.src.len < 8 || contexts.len < 512 || recent.len < 4] { return at; };
    if[now.map < 0 || now.map + 64 > (d.work.len as i64) || (now.far.len as i64) < FAR_CODES] { return at; };
    @unsafe {
        expr src_at     = bitcast[addr[d.src[0]], i64];
        expr dst_at     = bitcast[addr[dst[0]], i64];
        expr work_at    = bitcast[addr[d.work[0]], i64];
        expr near       = bitcast[addr[contexts[0]], i64];
        expr plain      = bitcast[addr[COMMANDS[0]], i64];
        expr map_at     = work_at +% (now.map << 2);
        expr far_map    = work_at +% ((DISTANCE_MAP + distances.current * 4) << 2);
        expr command_at = work_at +% (now.commands_at << 2);
        expr one_table  = work_at +% ((deref[raw_at[map_at], u32] as i64) << 2);
        expr same_code  = now.same_code;
        expr postfix    = now.postfix as u64;
        expr far        = bitcast[addr[now.far[0]], i64];
        expr window     = now.window;
        expr bits_end   = d.end;
        expr out_limit  = dst_at +% if_less[now.end, (dst.len as i64) - 32];
        mut out         = dst_at +% at;
        mut bit_at      = d.bit_at;
        mut lits_left   = literals.left;
        mut comms_left  = commands.left;
        mut dists_left  = distances.left;
        mut r0          = recent[0];
        mut r1          = recent[1];
        mut r2          = recent[2];
        mut r3          = recent[3];
        limit[comms_left > 0 && bits_end -% bit_at > 320] {
            mut w    = peek64[src_at +% (bit_at >> 3)] >> ((bit_at & 7) as u64);
            mut bits = bit_at;
            mut cell = deref[raw_at[command_at +% (((w & 255) as i64) << 2)], u32] as u64;
            if[(cell & 255) > 8] {
                expr more = (w >> 8) & ((1 << ((cell & 255) -% 8)) -% 1);
                set cell  = deref[raw_at[command_at +% ((((cell >> 8) +% more) << 2) as[truncate, i64])], u32] as u64;
            };
            expr c           = (cell >> 8) & 1023;
            expr used        = cell & 255;
            expr whole       = cell >> CELL_BITS;
            set bits         = bit_at +% (whole as[truncate, i64]);
            set w            = w >> used;
            expr what        = deref[raw_at[plain +% ((c << 3) as[truncate, i64])], u64];
            expr insert_bits = (what >> 32) & 255;
            expr insert      = ((what & 65535) +% (w & ((1 << insert_bits) -% 1))) as[truncate, i64];
            set w            = w >> insert_bits;
            if[whole > 57] {
                expr there = bit_at +% ((used +% insert_bits) as[truncate, i64]);
                set w      = peek64[src_at +% (there >> 3)] >> ((there & 7) as u64);
            };
            expr copy_n = (((what >> 16) & 65535) +% (w & ((1 << ((what >> 40) & 255)) -% 1))) as[truncate, i64];

            expr stop = out +% insert;
            expr end  = stop +% copy_n;
            if[end > out_limit] { break; };

            mut to_at = out;
            if[insert > 0] {
                if[insert > lits_left || (insert << 4) +% 320 > bits_end -% bit_at] { break; };
                set lits_left  = lits_left -% insert;
                set w          = peek64[src_at +% (bits >> 3)] >> ((bits & 7) as u64);
                mut taken: i64 = 0; // bits of w
                if[same_code] {
                    limit {
                        set cell = deref[raw_at[one_table +% (((w & 255) as i64) << 2)], u32] as u64;
                        if[(cell & 255) > 8] {
                            expr more = (w >> 8) & ((1 << ((cell & 255) -% 8)) -% 1);
                            set cell = deref[
                                raw_at[one_table +% ((((cell >> 8) +% more) << 2) as[truncate, i64])],
                                u32,
                            ] as u64;
                        };
                        set deref[raw_at[to_at], u8] = ((cell >> 8) & 255) as u8;
                        set to_at                    = to_at +% 1;
                        set w                        = w >> (cell & 255);
                        set taken                    = taken +% ((cell & 255) as i64);
                        if[to_at >= stop] { break; };
                        if[taken > 42] {
                            set bits  = bits +% taken;
                            set taken = 0;
                            set w     = peek64[src_at +% (bits >> 3)] >> ((bits & 7) as u64);
                        };
                    };
                } else {
                    mut p1 = deref[raw_at[to_at -% 1], u8] as i64;
                    mut p2 = deref[raw_at[to_at -% 2], u8] as i64;
                    limit {
                        expr context = (deref[raw_at[near +% p1], u8] | deref[raw_at[near +% 256 +% p2], u8]) as i64;
                        expr table   = work_at +% ((deref[raw_at[map_at +% (context << 2)], u32] as i64) << 2);
                        set cell     = deref[raw_at[table +% (((w & 255) as i64) << 2)], u32] as u64;
                        if[(cell & 255) > 8] {
                            expr more = (w >> 8) & ((1 << ((cell & 255) -% 8)) -% 1);
                            set cell = deref[
                                raw_at[table +% ((((cell >> 8) +% more) << 2) as[truncate, i64])],
                                u32,
                            ] as u64;
                        };
                        set p2                       = p1;
                        set p1                       = ((cell >> 8) & 255) as i64;
                        set deref[raw_at[to_at], u8] = (p1 & 255) as u8;
                        set to_at                    = to_at +% 1;
                        set w                        = w >> (cell & 255);
                        set taken                    = taken +% ((cell & 255) as i64);
                        if[to_at >= stop] { break; };
                        if[taken > 42] {
                            set bits  = bits +% taken;
                            set taken = 0;
                            set w     = peek64[src_at +% (bits >> 3)] >> ((bits & 7) as u64);
                        };
                    };
                };
                set bits = bits +% taken;
            };

            mut distance  = r0;
            mut code: i64 = 0;
            if[c >= 128] {
                set dists_left = dists_left -% 1;
                mut context    = copy_n -% 2;
                if[context > 3] { set context = 3; };
                expr table = work_at +% ((deref[raw_at[far_map +% (context << 2)], u32] as i64) << 2);
                set w      = peek64[src_at +% (bits >> 3)] >> ((bits & 7) as u64);
                set cell   = deref[raw_at[table +% (((w & 255) as i64) << 2)], u32] as u64;
                if[(cell & 255) > 8] {
                    expr more = (w >> 8) & ((1 << ((cell & 255) -% 8)) -% 1);
                    set cell  = deref[raw_at[table +% ((((cell >> 8) +% more) << 2) as[truncate, i64])], u32] as u64;
                };
                set bits = bits +% ((cell >> CELL_BITS) as[truncate, i64]);
                set w    = w >> (cell & 255);
                set code = ((cell >> 8) & 1023) as i64;
                if[code >= 16] {
                    expr base    = deref[raw_at[far +% (code << 3)], u64];
                    expr extra   = base >> AFTER;
                    set distance = ((base & CODE_BASE) +% ((w & ((1 << extra) -% 1)) << postfix)) as[truncate, i64];
                } elif[code >= 4] {
                    // one of the last two, give or take 1 to 3
                    mut k = code -% 4;
                    if[k >= 6] {
                        set distance = r1;
                        set k        = k -% 6;
                    };
                    expr by = (k >> 1) +% 1;
                    if[(k & 1) == 0] { set distance = distance -% by; } else { set distance = distance +% by; };
                } elif[code == 1] {
                    set distance = r1;
                } elif[code == 2] {
                    set distance = r2;
                } elif[code == 3] {
                    set distance = r3;
                };
            };
            if[distance > window || distance > stop -% dst_at || (distance <= 0 || dists_left < 0)] {
                // none of it counts
                set lits_left = lits_left +% insert;
                if[c >= 128] { set dists_left = dists_left +% 1; };
                break;
            };

            // the command is good: from here on it counts
            if[code != 0] {
                set r3 = r2;
                set r2 = r1;
                set r1 = r0;
                set r0 = distance;
            };
            set comms_left = comms_left -% 1;
            set bit_at     = bits;
            set out        = end;
            mut from_at    = stop -% distance;
            set to_at      = stop;
            if[distance < 8] {
                // eight bytes one by one; from there on a multiple of the
                // distance that is 8 or more reaches no further back
                expr eight = to_at +% 8;
                limit[to_at < eight] {
                    set deref[raw_at[to_at], u8] = deref[raw_at[from_at], u8];
                    set to_at                    = to_at +% 1;
                    set from_at                  = from_at +% 1;
                };
                set from_at = to_at -% ((0x0e0c0a0809080800 >> (distance << 3)) & 255);
            };
            limit {
                set deref[raw_at[to_at], u64]      = peek64[from_at];
                set deref[raw_at[to_at +% 8], u64] = peek64[from_at +% 8];
                set to_at                          = to_at +% 16;
                set from_at                        = from_at +% 16;
                if[to_at >= end] { break; };
            };
        };
        set d.bit_at       = bit_at;
        set literals.left  = lits_left;
        set commands.left  = comms_left;
        set distances.left = dists_left;
        set recent[0]      = r0;
        set recent[1]      = r1;
        set recent[2]      = r2;
        set recent[3]      = r3;
        return out -% dst_at;
    };
}

/*
 * Literals alone, dst[at until stop] or as many of them as have 128 bits or
 * more left in src before each load: for the long runs that commands_inside
 * leaves to its caller. Returns where it stopped. The tables are what
 * build_table made, whose cells lead to no place outside of work; a load
 * gives 57 bits, and a literal takes 15 at most.
 */
private func literals_inside[
    d: Decoder,
    now: Codes,
    contexts: slice[u8],
    dst: mut slice[u8],
    at: i64,
    stop: i64,
] return[i64] {
    if[at < 2 || at >= stop || stop > (dst.len as i64) || d.bit_at < 0 || contexts.len < 512] { return at; };
    if[now.map < 0 || now.map + 64 > (d.work.len as i64) || d.end - d.bit_at < 128 || d.end > (d.src.len as i64) * 8] { return at; };
    @unsafe {
        expr src_at   = bitcast[addr[d.src[0]], i64];
        expr dst_at   = bitcast[addr[dst[0]], i64];
        expr work_at  = bitcast[addr[d.work[0]], i64];
        expr near     = bitcast[addr[contexts[0]], i64];
        expr map_at   = work_at +% (now.map << 2);
        expr bits_end = d.end -% 128;
        expr far      = dst_at +% stop;
        mut out       = dst_at +% at;
        mut bits      = d.bit_at;
        mut p1        = deref[raw_at[out -% 1], u8] as i64;
        mut p2        = deref[raw_at[out -% 2], u8] as i64;
        mut table     = work_at +% ((deref[raw_at[map_at], u32] as i64) << 2);
        limit[out < far && bits <= bits_end] {
            mut w          = peek64[src_at +% (bits >> 3)] >> ((bits & 7) as u64);
            mut taken: i64 = 0; // bits of w
            limit {
                if[!now.same_code] {
                    expr context = (deref[raw_at[near +% p1], u8] | deref[raw_at[near +% 256 +% p2], u8]) as i64;
                    set table    = work_at +% ((deref[raw_at[map_at +% (context << 2)], u32] as i64) << 2);
                };
                mut cell = deref[raw_at[table +% (((w & 255) as i64) << 2)], u32] as u64;
                if[(cell & 255) > 8] {
                    expr more = (w >> 8) & ((1 << ((cell & 255) -% 8)) -% 1);
                    set cell  = deref[raw_at[table +% ((((cell >> 8) +% more) << 2) as[truncate, i64])], u32] as u64;
                };
                set p2                     = p1;
                set p1                     = ((cell >> 8) & 255) as i64;
                set deref[raw_at[out], u8] = (p1 & 255) as u8;
                set out                    = out +% 1;
                set w                      = w >> (cell & 255);
                set taken                  = taken +% ((cell & 255) as i64);
                if[taken > 42 || out >= far] { break; };
            };
            set bits = bits +% taken;
        };
        set d.bit_at = bits;
        return out -% dst_at;
    };
}

/*
 * What each distance code from 16 on stands for: the distance itself, or the
 * least one and, above bit AFTER, how many bits follow that add to it.
 */
private func fill_far[far: mut slice[u64], postfix: i64, direct: i64] {
    over[k = 0 until direct] { set far[16 + k] = (k + 1) as u64; };
    over[v = 0 until 48 << postfix] {
        expr high                = v >> postfix;
        expr bits                = 1 + (high >> 1);
        expr first               = ((2 + (high & 1)) << bits) - 4;
        expr least               = (first << postfix) + (v & ((1 << postfix) - 1)) + direct + 1;
        set far[16 + direct + v] = ((bits << AFTER) | least) as u64;
    };
}

// One compressed meta-block of `len` bytes to dst[start..].
private func meta_block[
    d: Decoder,
    dst: mut slice[u8],
    start: i64,
    len: i64,
    window: i64,
    recent: mut slice[i64],
] return[bool!error::CompError] {
    set d.free    = TABLES;
    mut literals  = blocks_new[];
    mut commands  = blocks_new[];
    mut distances = blocks_new[];
    d.read_blocks[literals]?;
    d.read_blocks[commands]?;
    d.read_blocks[distances]?;
    expr postfix = d.take_bits[2];
    expr direct  = d.take_bits[4] << postfix;
    mut how: array[u8, 256];
    over[t = 0 until literals.types] { set how[t] = d.take_bits[2] as u8; };
    expr literal_codes  = d.read_map[LITERAL_MAP, literals.types * 64]?;
    expr distance_codes = d.read_map[DISTANCE_MAP, distances.types * 4]?;

    // where each code's table is; the maps are made to point at them
    mut tables: array[u32, 256];
    over[k = 0 until literal_codes] { set tables[k] = d.read_code[256, COMMANDS[0 until 0]]? as u32; };
    over[k = LITERAL_MAP until LITERAL_MAP + literals.types * 64] {
        set d.work[k] = tables[d.work[k]];
    };
    mut far: array[u64, 520]; // FAR_CODES
    fill_far[far[..], postfix, direct];
    mut command_tables: array[u32, 256];
    over[k = 0 until commands.types] { set command_tables[k] = d.read_code[COMMAND_CODES, COMMANDS[..]]? as u32; };
    over[k = 0 until distance_codes] { set tables[k] = d.read_code[16 + direct + (48 << postfix), far[..]]? as u32; };
    over[k = DISTANCE_MAP until DISTANCE_MAP + distances.types * 4] {
        set d.work[k] = tables[d.work[k]];
    };
    if[d.overrun[]] { return Err[error::CompError.Truncated]; };

    mut contexts: array[u8, 512];
    fill_contexts[how[0] as i64, contexts[..]];
    expr end = start + len;
    mut now = Codes[
        map = LITERAL_MAP,
        same_code = one_code[d.work, LITERAL_MAP],
        commands_at = command_tables[0] as i64,
        postfix = postfix,
        far = far[..],
        window = window,
        end = end,
    ];
    mut at      = start;
    mut p1: i64 = 0;
    mut p2: i64 = 0;
    limit[at < end] {
        if[UNALIGNED && end - at > 64] {
            set at = commands_inside[d, now, literals, commands, distances, contexts[..], recent, dst, at];
            if[at == end] { break; };
        };
        if[commands.left == 0] {
            d.next_block[commands];
            set now.commands_at = command_tables[commands.current] as i64;
        };
        set commands.left -= 1;
        expr c      = d.symbol[now.commands_at] & CELL_SYMBOL;
        expr cell   = c >> 6;
        expr ic     = (CELL_INSERT[cell] as i64) + ((c >> 3) & 7);
        expr cc     = (CELL_COPY[cell] as i64) + (c & 7);
        expr insert = (INSERT_BASE[ic] as i64) + d.take_bits[INSERT_BITS[ic] as i64];
        expr copy_n = (COPY_BASE[cc] as i64) + d.take_bits[COPY_BITS[cc] as i64];
        if[d.overrun[]] { return Err[error::CompError.Truncated]; };
        if[insert > end - at] { return Err[error::CompError.CorruptData]; };

        expr stop = at + insert;
        if[at < stop && !now.same_code] {
            // the bytes before, once the copy that wrote them is known
            set p1 = 0;
            set p2 = 0;
            if[at > 0] { set p1 = dst[at - 1] as i64; };
            if[at > 1] { set p2 = dst[at - 2] as i64; };
        };
        limit[at < stop] {
            if[literals.left == 0] {
                d.next_block[literals];
                if[d.overrun[]] { return Err[error::CompError.Truncated]; };
                set now.map       = LITERAL_MAP + literals.current * 64;
                set now.same_code = one_code[d.work, now.map];
                fill_contexts[how[literals.current] as i64, contexts[..]];
                if[at > 0] { set p1 = dst[at - 1] as i64; };
                if[at > 1] { set p2 = dst[at - 2] as i64; };
            };
            expr run = if_less[stop, at + literals.left];
            set literals.left -= run - at;
            if[UNALIGNED && at >= 2 && run - at >= 8] {
                set at = literals_inside[d, now, contexts[..], dst, at, run];
                set p1 = dst[at - 1] as i64;
                set p2 = dst[at - 2] as i64;
            };
            if[now.same_code] {
                expr table = d.work[now.map] as i64;
                limit[at < run] {
                    set dst[at] = d.symbol[table] as u8;
                    set at += 1;
                };
            } else {
                limit[at < run] {
                    expr context = (contexts[p1] as i64) | (contexts[256 + p2] as i64);
                    set p2       = p1;
                    set p1       = d.symbol[d.work[now.map + context] as i64];
                    set dst[at]  = p1 as u8;
                    set at += 1;
                };
            };
        };
        if[at == end] { break; };

        // what the copy is from
        mut code: i64 = 0;
        if[c >= 128] {
            if[distances.left == 0] { d.next_block[distances]; };
            set distances.left -= 1;
            expr context = if_less[copy_n - 2, 3];
            set code     = d.symbol[d.work[DISTANCE_MAP + distances.current * 4 + context] as i64] & CELL_SYMBOL;
        };
        mut distance: i64 = 0;
        if[code < 4] {
            set distance = recent[code];
        } elif[code < 16] {
            // one of the last two, give or take 1 to 3
            mut k = code - 4;
            if[k < 6] { set distance = recent[0]; } else { set distance = recent[1]; set k -= 6; };
            expr by = (k >> 1) + 1;
            if[(k & 1) == 0] { set distance -= by; } else { set distance += by; };
            if[distance <= 0] { return Err[error::CompError.CorruptData]; };
        } else {
            expr base    = far[code];
            set distance = ((base & CODE_BASE) as i64) + (d.take_bits[(base >> AFTER) as i64] << postfix);
        };
        if[d.overrun[]] { return Err[error::CompError.Truncated]; };

        expr reach = if_less[window, at];
        if[distance <= reach] {
            if[code != 0] {
                set recent[3] = recent[2];
                set recent[2] = recent[1];
                set recent[1] = recent[0];
                set recent[0] = distance;
            };
            if[copy_n > end - at] { return Err[error::CompError.CorruptData]; };
            copy_match[dst, at, distance, copy_n, dst.len as i64];
            set at += copy_n;
            continue;
        };
        // farther back than there is anything: a word of the dictionary
        if[copy_n < MIN_WORD || copy_n > MAX_WORD] { return Err[error::CompError.CorruptData]; };
        expr id     = distance - reach - 1;
        expr bits   = WORD_BITS[copy_n] as i64;
        expr change = id >> bits;
        if[change >= TRANSFORMS] { return Err[error::CompError.CorruptData]; };
        mut word: array[u8, 64];
        expr n = dictionary_word[copy_n, id & ((1 << bits) - 1), change, word[..]];
        if[n > end - at] { return Err[error::CompError.CorruptData]; };
        copy_near[dst, at, word[..], 0, n, dst.len as i64];
        set at += n;
    };
    return Ok[true];
}

// whether all 64 contexts of a block type use one code
private func one_code[work: slice[u32], map: i64] return[bool] {
    over[k = 1 until 64] {
        if[work[map + k] != work[map]] { return false; };
    };
    return true;
}
