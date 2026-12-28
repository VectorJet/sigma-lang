/*
 * std/comp/bzip2/decode — the bzip2 decoder.
 *
 * A block is undone in four steps: up to six prefix codes that take turns
 * every 50 symbols, a move-to-front list with its runs of zeros, the
 * Burrows-Wheeler transform, and a run-length code on top. The transform
 * needs a word per byte of the block, which is the caller's work.
 */

mode[functional];

use[std::comp::bzip2];
use[std::comp::checksum];
use[std::comp::error];
use[UNALIGNED, if_less, load64, peek64, poke64 from std::comp::wire];

// for blocks of 900 kB, the largest there are
const DECODE_WORK: i64 = 900000;

const BLOCK_MAGIC: i64 = 0x314159265359;
const END_MAGIC: i64   = 0x177245385090;
const BLOCK_UNIT: i64  = 100000;

const MAX_CODES: i64   = 6;
const MAX_LENGTH: i64  = 20;
const MAX_SYMBOLS: i64 = 258;
const TURN: i64        = 50; // symbols until the next selector

private const FAST: i64 = 10; // bits looked up at once

const CRC_POLY: u32 = 0x04c11db7;

// The CRC-32 here has the high bit first, unlike the one of gzip. With its
// bytes in reverse the two take the same steps, so the table, 8 rows of 256,
// is that of crc_slice8 made of such cells.
internal func crc_table[t: mut slice[u32]] {
    over[b = 0 until 256] {
        mut c = (b as u32) << 24;
        over[k = 0 until 8] {
            if[(c & 0x80000000) != 0] { set c = (c << 1) ^^ CRC_POLY; } else { set c = c << 1; };
        };
        set t[b] = turned[c];
    };
    over[b = 0 until 1792] { set t[256 + b] = (t[b] >> 8) ^^ t[(t[b] & 255) as i64]; };
}

private isolated func turned[c: u32] return[u32] {
    return (c >> 24) | ((c >> 8) & 0xff00) | ((c << 8) & 0xff0000) | (c << 24);
}

internal func crc_of[t: slice[u32], data: slice[u8]] return[u32] {
    return turned[checksum::crc_slice8[0xffffffff, data, t]] ^^ 0xffffffff;
}

// the CRC of a stream is made of those of its blocks
internal func combine[whole: u32, part: u32] return[u32] {
    return ((whole << 1) | (whole >> 31)) ^^ part;
}

store Decoder {
    src:          slice[u8];
    end:          i64;              // src in bits
    mut bit_at:   i64;
    mut fast:     array[u16, 6144]; // 1024 a code: symbol << 5 | length
    mut limits:   array[i64, 132];  // 22 a code: the first value too large for a length
    mut firsts:   array[i64, 132];  // where in `order` a length starts, less its first code
    mut order:    array[u16, 1548]; // 258 a code: symbols by length
    mut selector: array[u8, 18002];
    mut table:    array[u32, 2048];

    // the next bits, the first of them highest; 57 or more, zeros past the end
    private op peek[self: Decoder] return[u64] {
        expr at    = self.bit_at >> 3;
        mut w: u64 = 0;
        if[at + 8 <= (self.src.len as i64)] {
            set w = load64[self.src, at];
            set w = ((w & 0x00ff00ff00ff00ff) << 8) | ((w >> 8) & 0x00ff00ff00ff00ff);
            set w = ((w & 0x0000ffff0000ffff) << 16) | ((w >> 16) & 0x0000ffff0000ffff);
            set w = (w << 32) | (w >> 32);
        } else {
            over[k = 0 until 8] {
                set w = w << 8;
                if[at + k < (self.src.len as i64)] { set w = w | (self.src[at + k] as u64); };
            };
        };
        return w << ((self.bit_at & 7) as u64);
    }

    // The next n bits, 1 <= n <= 48.
    op take_bits[self: Decoder, n: i64] return[i64] {
        expr v = self.peek[] >> ((64 - n) as u64);
        set self.bit_at += n;
        return v as i64;
    }

    op overrun[self: Decoder] return[bool] {
        return self.bit_at > self.end;
    }

    // The symbol the bits w begin with, for one longer than FAST: symbol << 5
    // and its length, or -1 for a bit pattern the code does not have.
    private op long_symbol[self: Decoder, code: i64, w: u64] return[i64] {
        expr v = (w >> 43) as i64; // 21 bits
        mut l  = FAST + 1;
        limit[l <= MAX_LENGTH && v >= self.limits[code * 22 + l]] { set l += 1; };
        if[l > MAX_LENGTH] { return 0 - 1; };
        expr s = self.order[code * MAX_SYMBOLS + (v >> (21 - l)) + self.firsts[code * 22 + l]] as i64;
        return (s << 5) | l;
    }

    private op build_code[self: Decoder, code: i64, lens: slice[u8]] return[bool] {
        mut count: array[i64, 22];
        over[s = 0 until lens.len] { set count[lens[s] as i64] += 1; };
        mut value: i64 = 0; // the next code, as 21 bits
        mut n: i64     = 0;
        over[k = 0 until 1 << FAST] { set self.fast[(code << FAST) + k] = 0; };
        over[l = 1 until MAX_LENGTH + 1] {
            set self.firsts[code * 22 + l] = n - (value >> (21 - l));
            over[s = 0 until lens.len as i64] {
                if[count[l] > 0 && (lens[s] as i64) == l] {
                    set self.order[code * MAX_SYMBOLS + n] = s as u16;
                    set n += 1;
                    if[value >= 1 << 21] { return false; };
                    if[l <= FAST] {
                        expr at = (code << FAST) + (value >> (21 - FAST));
                        over[k = at until at + (1 << (FAST - l))] { set self.fast[k] = ((s << 5) | l) as u16; };
                    };
                    set value += 1 << (21 - l);
                };
            };
            set self.limits[code * 22 + l] = value;
        };
        return true;
    }

    /*
     * Everything of a block up to the transform: its bytes, moved back from
     * the front, into the low 8 bits of tt. Returns how many there are.
     */
    op read_block[
        self: Decoder,
        tt: mut slice[u32],
        block_max: i64,
        counts: mut slice[i64],
    ] return[i64!error::CompError] {
        mut list: array[u8, 256];
        mut kinds: i64 = 0;
        expr groups    = self.take_bits[16];
        over[g = 0 until 16] {
            if[((groups >> (15 - g)) & 1) != 0] {
                expr members = self.take_bits[16];
                over[k = 0 until 16] {
                    if[((members >> (15 - k)) & 1) != 0] {
                        set list[kinds] = (g * 16 + k) as u8;
                        set kinds += 1;
                    };
                };
            };
        };
        if[kinds == 0] { return Err[error::CompError.CorruptData]; };
        expr alphabet = kinds + 2;
        expr codes    = self.take_bits[3];
        expr turns    = self.take_bits[15];
        if[codes < 2 || codes > MAX_CODES || turns == 0] { return Err[error::CompError.CorruptData]; };
        mut places: array[u8, 6] = [0, 1, 2, 3, 4, 5];
        over[t = 0 until turns] {
            mut j: i64 = 0;
            limit[self.take_bits[1] != 0] {
                set j += 1;
                if[j >= codes] { return Err[error::CompError.CorruptData]; };
            };
            expr v = places[j];
            limit[j > 0] {
                set places[j] = places[j - 1];
                set j -= 1;
            };
            set places[0] = v;
            // some encoders write more than a block can use
            if[t < 18002] { set self.selector[t] = v; };
        };
        if[self.overrun[]] { return Err[error::CompError.Truncated]; };
        over[c = 0 until codes] {
            mut lens: array[u8, 258];
            mut l = self.take_bits[5];
            over[s = 0 until alphabet] {
                limit {
                    if[l < 1 || l > MAX_LENGTH] { return Err[error::CompError.CorruptData]; };
                    if[self.take_bits[1] == 0] { break; };
                    if[self.take_bits[1] == 0] { set l += 1; } else { set l -= 1; };
                };
                set lens[s] = l as u8;
            };
            if[self.overrun[]] { return Err[error::CompError.Truncated]; };
            if[!self.build_code[c, lens[0 until alphabet]]] { return Err[error::CompError.CorruptData]; };
        };

        expr last      = alphabet - 1; // the symbol that ends the block
        expr room      = if_less[block_max, tt.len as i64];
        mut n: i64     = 0;
        mut run: i64   = 0;
        mut digit: i64 = 1;
        mut turn: i64  = 0;
        limit {
            if[turn >= turns || turn >= 18002] { return Err[error::CompError.CorruptData]; };
            expr code = self.selector[turn] as i64;
            set turn += 1;
            if[self.overrun[]] { return Err[error::CompError.Truncated]; };
            // two symbols are 40 bits at most, which each look at the input has
            over[pair = 0 until TURN / 2] {
                mut w = self.peek[];
                over[k = 0 until 2] {
                    mut c = self.fast[(code << FAST) + ((w >> 54) as i64)] as i64;
                    if[c == 0] {
                        set c = self.long_symbol[code, w];
                        if[c < 0] { return Err[error::CompError.CorruptData]; };
                    };
                    set self.bit_at += c & 31;
                    set w  = w << ((c & 31) as u64);
                    expr s = c >> 5;
                    if[s < 2] {
                        // a run of the front byte, in digits 1 and 2 of base two
                        if[digit > block_max] { return Err[error::CompError.CorruptData]; };
                        set run += digit << s;
                        set digit = digit << 1;
                        continue;
                    };
                    if[run > 0] {
                        if[run > room - n] {
                            if[run > block_max - n] { return Err[error::CompError.CorruptData]; };
                            return Err[error::CompError.ScratchTooSmall];
                        };
                        expr b = list[0];
                        set counts[b as i64] += run;
                        over[i = n until n + run] { set tt[i] = b as u32; };
                        set n += run;
                        set run   = 0;
                        set digit = 1;
                    };
                    if[s == last] {
                        if[self.overrun[]] { return Err[error::CompError.Truncated]; };
                        return Ok[n];
                    };
                    if[n >= room] {
                        if[n >= block_max] { return Err[error::CompError.CorruptData]; };
                        return Err[error::CompError.ScratchTooSmall];
                    };
                    expr b = to_front[list[..], s - 1];
                    set counts[b as i64] += 1;
                    set tt[n] = b as u32;
                    set n += 1;
                };
            };
        };
    }
}

/*
 * Take the byte at j to the front, those before it one place back, and return
 * it. The list is 256 bytes long. Up to the eighth place that is one word;
 * further back, words from the end on, each loaded before it is written over.
 */
private func to_front[list: mut slice[u8], j: i64] return[u8] {
    expr b = list[j];
    if[!UNALIGNED || list.len < 8] {
        mut k = j;
        limit[k > 0] {
            set list[k] = list[k - 1];
            set k -= 1;
        };
        set list[0] = b;
        return b;
    };
    @unsafe {
        expr at = bitcast[addr[list[0]], i64];
        expr w  = peek64[at];
        if[j < 8] {
            expr moved = (0xffffffffffffffff >> ((56 -% (j << 3)) as[truncate, u64])) as u64;
            poke64[at, (((w << 8) | (b as u64)) & moved) | (w & ~moved)];
            return b;
        };
        mut k = j -% 7;
        limit[k > 8] {
            poke64[at +% k, peek64[at +% k -% 1]];
            set k = k -% 8;
        };
        poke64[at +% k, peek64[at +% k -% 1]];
        poke64[at, (w << 8) | (b as u64)];
    };
    return b;
}

// Follow the transform from `origin` and undo the last run-length code.
// Returns where the output ends.
private func unwind[
    tt: mut slice[u32],
    n: i64,
    origin: i64,
    counts: mut slice[i64],
    dst: mut slice[u8],
    start: i64,
] return[i64!error::CompError] {
    mut sum: i64 = 0;
    over[b = 0 until 256] {
        expr c        = counts[b];
        set counts[b] = sum;
        set sum += c;
    };
    // over each byte, where the one after it is
    over[i = 0 until n] {
        expr b        = (tt[i] & 255) as i64;
        expr to_i     = counts[b];
        set tt[to_i]  = tt[to_i] | ((i as u32) << 8);
        set counts[b] = to_i + 1;
    };
    expr cap      = dst.len as i64;
    mut at        = start;
    mut p         = (tt[origin] >> 8) as i64;
    mut last: i64 = 0 - 1;
    mut same: i64 = 0;
    over[i = 0 until n] {
        expr e = tt[p];
        set p  = (e >> 8) as i64;
        expr b = (e & 255) as i64;
        if[same == 4] {
            // after four alike comes how many more there are
            if[b > cap - at] { return Err[error::CompError.OutputTooSmall]; };
            over[k = at until at + b] { set dst[k] = last as u8; };
            set at += b;
            set same = 0;
            set last = 0 - 1;
            continue;
        };
        if[b == last] { set same += 1; } else { set same = 1; };
        set last = b;
        if[at >= cap] { return Err[error::CompError.OutputTooSmall]; };
        set dst[at] = b as u8;
        set at += 1;
    };
    return Ok[at];
}

/*
 * Decode a .bz2 file: one stream or several in a row. dst has to hold all of
 * the output, work a word for each byte of the largest block: DECODE_WORK is
 * always enough, the file's own level times 100000 will do. Returns the
 * number of bytes written.
 */
func decompress[src: slice[u8], dst: mut slice[u8], work: mut slice[u32]] return[i64!error::CompError] {
    mut d = Decoder[src = src, end = (src.len as i64) * 8, bit_at = 0];
    crc_table[d.table[..]];
    if[src.len == 0] { return Err[error::CompError.Truncated]; };
    mut at: i64 = 0;
    limit[d.bit_at < d.end] {
        expr magic = d.take_bits[24];
        expr level = d.take_bits[8] - 48;
        if[d.overrun[]] { return Err[error::CompError.Truncated]; };
        if[magic != 0x425a68 || level < 1 || level > 9] { return Err[error::CompError.CorruptData]; };
        mut whole: u32 = 0;
        limit {
            expr kind = d.take_bits[48];
            expr sum  = d.take_bits[32] as u32;
            if[d.overrun[]] { return Err[error::CompError.Truncated]; };
            if[kind == END_MAGIC] {
                if[sum != whole] { return Err[error::CompError.BadChecksum]; };
                break;
            };
            if[kind != BLOCK_MAGIC] { return Err[error::CompError.CorruptData]; };
            // blocks scrambled to help a sorter; none written since 1997
            if[d.take_bits[1] != 0] { return Err[error::CompError.UnsupportedVersion]; };
            expr origin = d.take_bits[24];
            mut counts: array[i64, 256];
            expr n = d.read_block[work, level * BLOCK_UNIT, counts[..]]?;
            if[origin >= n] { return Err[error::CompError.CorruptData]; };
            expr start = at;
            set at     = unwind[work, n, origin, counts[..], dst, start]?;
            if[crc_of[d.table[..], dst[start until at]] != sum] { return Err[error::CompError.BadChecksum]; };
            set whole = combine[whole, sum];
        };
        set d.bit_at = (d.bit_at + 7) & ~7;
    };
    return Ok[at];
}
