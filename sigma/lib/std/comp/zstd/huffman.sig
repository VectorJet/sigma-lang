/*
 * std/comp/zstd/huffman — the prefix code of a block's literals (RFC 8878
 * §4.2): its description, four streams decoded side by side, and the encoder.
 *
 * A code is sent as weights: a symbol of weight w has one of 2^(w-1) equal
 * parts of the code space, and the last symbol's weight follows from the rest.
 */

mode[functional];

use[std::comp::bitsink];
use[std::comp::error];
use[std::comp::prefix];
use[std::comp::zstd];
use[std::core::integers];
use[if_less, load16, peek64, poke64, store16 from std::comp::wire];
use[raw_at from std::core::memory];

const MAX_CODE_BITS: i64 = 11;

store HuffmanTable {
    mut cell:  array[u16, 2048]; // symbol << 8 | length, by the next `log` bits
    mut log:   i64;
    mut ready: bool;

    // Read a code's description from the front of src; returns its length.
    op read[self: HuffmanTable, src: slice[u8]] return[i64!error::CompError] {
        if[src.len == 0] { return Err[error::CompError.Truncated]; };
        mut weights: array[u8, 256];
        mut n: i64 = 0;
        expr head  = src[0] as i64;
        mut used   = 1 + head;
        if[head >= 128] {
            set n    = head - 127;
            set used = 1 + (n + 1) / 2;
        };
        if[used > (src.len as i64)] { return Err[error::CompError.Truncated]; };
        if[head >= 128] {
            over[k = 0 until n] {
                expr pair = src[1 + k / 2];
                if[(k & 1) == 0] { set weights[k] = pair >> 4; } else { set weights[k] = pair & 15; };
            };
        } else {
            set n = read_weights[src[1 until used], weights[..]]?;
        };

        mut rank: array[i64, 17];
        mut sum: i64 = 0;
        over[k = 0 until n] {
            expr w = weights[k] as i64;
            if[w > MAX_CODE_BITS] { return Err[error::CompError.CorruptData]; };
            set rank[w] += 1;
            if[w > 0] { set sum += 1 << (w - 1); };
        };
        if[sum == 0] { return Err[error::CompError.CorruptData]; };
        expr log  = high_bit[sum] + 1;
        expr rest = (1 << log) - sum;
        if[log > MAX_CODE_BITS || (rest & (rest - 1)) != 0] {
            return Err[error::CompError.CorruptData];
        };
        set weights[n] = (high_bit[rest] + 1) as u8;
        set rank[weights[n] as i64] += 1;
        set n += 1;
        // the longest codes come in pairs
        if[rank[1] < 2 || (rank[1] & 1) != 0] { return Err[error::CompError.CorruptData]; };

        mut start: array[i64, 17];
        over[w = 1 until 16] {
            set start[w + 1] = start[w] + (rank[w] << (w - 1));
        };
        over[s = 0 until n] {
            expr w = weights[s] as i64;
            if[w > 0] {
                expr cells = 1 << (w - 1);
                expr v     = ((s << 8) | (log + 1 - w)) as u16;
                expr first = start[w];
                if[cells < 4 || first + cells > 2048] {
                    over[k = first until first + cells] { set self.cell[k] = v; };
                } else {
                    // a power of two, by fours
                    expr four = (v as u64) *% 0x0001000100010001;
                    // inside cell by the test above
                    @unsafe {
                        mut at    = bitcast[addr[self.cell[0]], i64] +% (first << 1);
                        expr stop = at +% (cells << 1);
                        limit[at < stop] {
                            poke64[at, four];
                            set at = at +% 8;
                        };
                    };
                };
                set start[w] = first + cells;
            };
        };
        set self.log   = log;
        set self.ready = true;
        return Ok[used];
    }

    // One stream into dst[at until end].
    private op decode_one[self: HuffmanTable, src: slice[u8], dst: mut slice[u8], at: i64, end: i64] return[bool] {
        mut bit_at = stream_end[src];
        if[bit_at < 0] { return false; };
        return self.finish_one[src, bit_at, dst, at, end];
    }

    private op finish_one[
        self: HuffmanTable,
        src: slice[u8],
        bits_left: i64,
        dst: mut slice[u8],
        at: i64,
        end: i64,
    ] return[bool] {
        mut bit_at = bits_left;
        mut p      = at;
        limit[p < end] {
            mut w     = bits_below[src, bit_at];
            expr stop = if_less[end, p + 5];
            limit[p < stop] {
                expr c     = self.cell[top[w, self.log]] as i64;
                set dst[p] = (c >> 8) as u8;
                set w      = w << ((c & 255) as u64);
                set bit_at -= c & 255;
                set p += 1;
            };
            if[bit_at < 0] { return false; };
        };
        return bit_at == 0;
    }

    /*
     * Decode the literals of a block into dst[at until at + n]: one stream,
     * or four of equal length behind a table of their sizes.
     */
    op decode[
        self: HuffmanTable,
        src: slice[u8],
        four: bool,
        dst: mut slice[u8],
        at: i64,
        n: i64,
    ] return[bool!error::CompError] {
        if[!four] {
            if[!self.decode_one[src, dst, at, at + n]] { return Err[error::CompError.CorruptData]; };
            return Ok[true];
        };
        if[(src.len as i64) < 10 || n < 6] { return Err[error::CompError.CorruptData]; };
        expr e1  = 6 + (load16[src, 0] as i64);
        expr e2  = e1 + (load16[src, 2] as i64);
        expr e3  = e2 + (load16[src, 4] as i64);
        expr len = (n + 3) / 4;
        if[e3 >= (src.len as i64) || len * 3 > n] { return Err[error::CompError.CorruptData]; };
        expr s1 = src[6 until e1];
        expr s2 = src[e1 until e2];
        expr s3 = src[e2 until e3];
        expr s4 = src[e3 until src.len as i64];
        mut b1  = stream_end[s1];
        mut b2  = stream_end[s2];
        mut b3  = stream_end[s3];
        mut b4  = stream_end[s4];
        if[b1 < 0 || b2 < 0 || b3 < 0 || b4 < 0] { return Err[error::CompError.CorruptData]; };
        mut p: i64 = 0;
        expr last  = n - len * 3; // the length of the last part, the shortest
        if[at < 0 || at + n > (dst.len as i64) || self.log < 1] { return Err[error::CompError.CorruptData]; };
        /*
         * Five codes of at most 11 bits fit in the 57 a load gives. i1 is
         * where the eight bytes with the next bits of s1 begin, and u1 how
         * many of their highest bits are used. A 1 goes in below the bits of
         * a load, so that the zeros below that 1 count the bits taken since.
         * A turn moves i1 by 7 bytes at most ((7 + 55) / 8), so there are
         * `low / 7 + 1` turns in which it is still inside s1; 5 codes a turn
         * keep the output in its part; and an index is `log` bits, 11 at
         * most, into 2048 cells.
         */
        @unsafe {
            expr down   = (64 -% self.log) as[truncate, u64];
            expr cells  = bitcast[addr[self.cell[0]], i64];
            expr dst_at = bitcast[addr[dst[0]], i64] +% at;
            expr s1_at  = bitcast[addr[s1[0]], i64];
            expr s2_at  = bitcast[addr[s2[0]], i64];
            expr s3_at  = bitcast[addr[s3[0]], i64];
            expr s4_at  = bitcast[addr[s4[0]], i64];
            mut o1      = dst_at;
            mut o2      = dst_at +% len;
            mut o3      = o2 +% len;
            mut o4      = o3 +% len;
            mut i1      = s1_at -% 8 +% ((b1 +% 7) >> 3);
            mut i2      = s2_at -% 8 +% ((b2 +% 7) >> 3);
            mut i3      = s3_at -% 8 +% ((b3 +% 7) >> 3);
            mut i4      = s4_at -% 8 +% ((b4 +% 7) >> 3);
            mut u1      = (0 -% b1) & 7;
            mut u2      = (0 -% b2) & 7;
            mut u3      = (0 -% b3) & 7;
            mut u4      = (0 -% b4) & 7;
            limit {
                expr low = if_less[if_less[i1 -% s1_at, i2 -% s2_at], if_less[i3 -% s3_at, i4 -% s4_at]];
                if[low < 0] { break; };
                mut turns = if_less[low / 7 + 1, (last -% p) / 5];
                if[turns <= 0] { break; };
                set p = p +% turns *% 5;
                limit[turns > 0] {
                    mut w1    = (peek64[i1] | 1) << (u1 as u64);
                    mut w2    = (peek64[i2] | 1) << (u2 as u64);
                    mut w3    = (peek64[i3] | 1) << (u3 as u64);
                    mut w4    = (peek64[i4] | 1) << (u4 as u64);
                    set w1    = code_out[w1, down, cells, o1 +% 0];
                    set w2    = code_out[w2, down, cells, o2 +% 0];
                    set w3    = code_out[w3, down, cells, o3 +% 0];
                    set w4    = code_out[w4, down, cells, o4 +% 0];
                    set w1    = code_out[w1, down, cells, o1 +% 1];
                    set w2    = code_out[w2, down, cells, o2 +% 1];
                    set w3    = code_out[w3, down, cells, o3 +% 1];
                    set w4    = code_out[w4, down, cells, o4 +% 1];
                    set w1    = code_out[w1, down, cells, o1 +% 2];
                    set w2    = code_out[w2, down, cells, o2 +% 2];
                    set w3    = code_out[w3, down, cells, o3 +% 2];
                    set w4    = code_out[w4, down, cells, o4 +% 2];
                    set w1    = code_out[w1, down, cells, o1 +% 3];
                    set w2    = code_out[w2, down, cells, o2 +% 3];
                    set w3    = code_out[w3, down, cells, o3 +% 3];
                    set w4    = code_out[w4, down, cells, o4 +% 3];
                    set w1    = code_out[w1, down, cells, o1 +% 4];
                    set w2    = code_out[w2, down, cells, o2 +% 4];
                    set w3    = code_out[w3, down, cells, o3 +% 4];
                    set w4    = code_out[w4, down, cells, o4 +% 4];
                    set u1    = integers::ctz[w1];
                    set i1    = i1 -% (u1 >> 3);
                    set u1    = u1 & 7;
                    set o1    = o1 +% 5;
                    set u2    = integers::ctz[w2];
                    set i2    = i2 -% (u2 >> 3);
                    set u2    = u2 & 7;
                    set o2    = o2 +% 5;
                    set u3    = integers::ctz[w3];
                    set i3    = i3 -% (u3 >> 3);
                    set u3    = u3 & 7;
                    set o3    = o3 +% 5;
                    set u4    = integers::ctz[w4];
                    set i4    = i4 -% (u4 >> 3);
                    set u4    = u4 & 7;
                    set o4    = o4 +% 5;
                    set turns = turns -% 1;
                };
            };
            set b1 = ((i1 +% 8 -% s1_at) << 3) -% u1;
            set b2 = ((i2 +% 8 -% s2_at) << 3) -% u2;
            set b3 = ((i3 +% 8 -% s3_at) << 3) -% u3;
            set b4 = ((i4 +% 8 -% s4_at) << 3) -% u4;
        };
        if[!self.finish_one[s1, b1, dst, at + p, at + len] ||
            !self.finish_one[s2, b2, dst, at + len + p, at + len * 2] ||
            !self.finish_one[s3, b3, dst, at + len * 2 + p, at + len * 3] ||
            !self.finish_one[s4, b4, dst, at + len * 3 + p, at + n]] {
            return Err[error::CompError.CorruptData];
        };
        return Ok[true];
    }
}

func huffman_table_new[] return[HuffmanTable] {
    return HuffmanTable[log = 0, ready = false];
}

// Write the symbol of the code that w begins with; w without that code.
// unsafe: `cells` must have 2^(64 - down) cells, and `out` room for a byte
private isolated @unsafe func code_out[w: u64, down: u64, cells: i64, out: i64] return[u64] {
    expr c                     = deref[raw_at[cells +% (((w >> down) << 1) as[truncate, i64])], u16] as u64;
    set deref[raw_at[out], u8] = ((c >> 8) & 255) as u8;
    return w << (c & 63);
}

// weights sent through FSE: two states that take turns
private func read_weights[src: slice[u8], out: mut slice[u8]] return[i64!error::CompError] {
    mut counts = fse_counts_new[];
    counts.read[src, MAX_CODE_BITS + 1, 6]?;
    mut table = fse_table_new[];
    mut values: array[u32, 16];
    mut extra: array[u8, 16];
    over[k = 0 until 16] { set values[k] = k as u32; };
    if[!table.build[counts.count[0 until counts.len], counts.log, values[..], extra[..]]] {
        return Err[error::CompError.CorruptData];
    };
    if[counts.used >= (src.len as i64)] { return Err[error::CompError.Truncated]; };
    expr s     = src[counts.used until src.len as i64];
    mut bit_at = stream_end[s];
    if[bit_at < 2 * table.log] { return Err[error::CompError.CorruptData]; };
    mut state = top[bits_below[s, bit_at], table.log];
    set bit_at -= table.log;
    mut other = top[bits_below[s, bit_at], table.log];
    set bit_at -= table.log;
    mut n: i64 = 0;
    limit {
        if[n >= 254] { return Err[error::CompError.CorruptData]; };
        expr c     = table.cell[state];
        set out[n] = (c & 255) as u8;
        set n += 1;
        expr bits = ((c >> 40) & 255) as i64;
        if[bits > bit_at] {
            // out of bits: the other state holds the last weight
            set out[n] = (table.cell[other] & 255) as u8;
            return Ok[n + 1];
        };
        set state = ((c >> 48) as i64) + top[bits_below[s, bit_at], bits];
        set bit_at -= bits;
        expr t    = state;
        set state = other;
        set other = t;
    };
}

// ---- encoding -----------------------------------------------------------------

private func write_weights[weights: slice[u8], dst: mut slice[u8], at: i64] return[i64] {
    expr n = weights.len as i64;
    mut freqs: array[u32, 12];
    over[k = 0 until n] { set freqs[weights[k] as i64] += 1; };
    mut kinds: i64 = 0;
    mut most: i64  = 0;
    over[w = 0 until 12] {
        if[freqs[w] != 0] {
            set kinds += 1;
            set most = w;
        };
    };
    if[n > 2 && kinds > 1] {
        expr log = table_log[n, kinds, 6];
        mut counts: array[i16, 12];
        normalize[freqs[0 until most + 1], n, log, counts[..]];
        mut sink = bitsink::bit_sink[dst, at + 1];
        write_counts[sink, counts[0 until most + 1], log];
        mut enc = fse_encoder_new[];
        enc.build[counts[0 until most + 1], log];
        // backwards, the states taking turns; the decoder begins with the
        // state of the even weights
        mut even: i64 = 0 - 1;
        mut odd: i64  = 0 - 1;
        mut k         = n - 1;
        limit[k >= 0] {
            expr w = weights[k] as i64;
            if[(k & 1) == 0] {
                if[even < 0] { set even = enc.first[w]; } else { set even = enc.step_back[sink, even, w]; };
            } else {
                if[odd < 0] { set odd = enc.first[w]; } else { set odd = enc.step_back[sink, odd, w]; };
            };
            set k -= 1;
        };
        enc.finish[sink, odd];
        enc.finish[sink, even];
        sink.put[1, 1];
        expr len = sink.align[] - at - 1;
        if[!sink.full && len < 128 && (len < (n + 1) / 2 || n > 128)] {
            set dst[at] = len as u8;
            return at + 1 + len;
        };
    };
    if[n > 128 || at + 1 + (n + 1) / 2 > (dst.len as i64)] { return 0 - 1; };
    set dst[at] = (127 + n) as u8;
    over[k = 0 until (n + 1) / 2] {
        mut pair = weights[k * 2] << 4;
        if[k * 2 + 1 < n] { set pair = pair | weights[k * 2 + 1]; };
        set dst[at + 1 + k] = pair;
    };
    return at + 1 + (n + 1) / 2;
}

// `cells` has for every byte its code in the highest bits and the length of
// that in the lowest.
private func write_stream[data: slice[u8], cells: slice[u64], dst: mut slice[u8], at: i64] return[i64] {
    mut sink = bitsink::bit_sink[dst, at];
    mut k    = data.len as i64;
    /*
     * Five codes of at most 11 bits a word, on top of 7 bits held. The words
     * end inside dst, k stays in data, and cells has an entry for every byte.
     *
     * `acc` holds its bits at the top, the latest highest, so that making
     * room for a code and counting it take the cell as it is: a shift goes by
     * the lowest six bits alone. The length that comes into acc with a code
     * is below the bits held, which are 51 at most after four, and is shifted
     * out; only the fifth could reach it.
     */
    if[k >= 5 && cells.len >= 256 && at >= 0 && at + 8 <= (dst.len as i64)] {
        @unsafe {
            expr data_at  = bitcast[addr[data[0]], i64];
            expr cell_at  = bitcast[addr[cells[0]], i64];
            expr dst_at   = bitcast[addr[dst[0]], i64];
            expr room     = dst_at +% (dst.len as i64) -% 8;
            expr first    = data_at +% 5;
            mut from_     = data_at +% k;
            mut out       = dst_at +% at;
            mut acc: u64  = 0;
            mut held: u64 = 0;
            limit[from_ >= first && out <= room] {
                expr c1  = deref[raw_at[cell_at +% ((deref[raw_at[from_ -% 1], u8] as i64) << 3)], u64];
                set acc  = (acc >> (c1 & 63)) | c1;
                set held = held +% c1;
                expr c2  = deref[raw_at[cell_at +% ((deref[raw_at[from_ -% 2], u8] as i64) << 3)], u64];
                set acc  = (acc >> (c2 & 63)) | c2;
                set held = held +% c2;
                expr c3  = deref[raw_at[cell_at +% ((deref[raw_at[from_ -% 3], u8] as i64) << 3)], u64];
                set acc  = (acc >> (c3 & 63)) | c3;
                set held = held +% c3;
                expr c4  = deref[raw_at[cell_at +% ((deref[raw_at[from_ -% 4], u8] as i64) << 3)], u64];
                set acc  = (acc >> (c4 & 63)) | c4;
                set held = held +% c4;
                expr c5  = deref[raw_at[cell_at +% ((deref[raw_at[from_ -% 5], u8] as i64) << 3)], u64];
                set acc  = (acc >> (c5 & 63)) | (c5 & ~255);
                set held = held +% c5;
                set held = held & 63;
                poke64[out, acc >> ((64 -% held) & 63)];
                set out   = out +% ((held >> 3) as i64);
                set held  = held & 7;
                set from_ = from_ -% 5;
            };
            set k       = from_ -% data_at;
            set sink.at = out -% dst_at;
            if[held > 0] { set sink.acc = acc >> (64 -% held); };
            set sink.count = held as i64;
        };
    };
    limit[k > 0] {
        set k -= 1;
        expr c = cells[data[k]];
        expr l = c & 255;
        sink.put[c >> (64 - l), l as i64];
    };
    sink.put[1, 1];
    expr end = sink.align[];
    if[sink.full] { return 0 - 1; };
    return end;
}

/*
 * How often each byte occurs. The same byte twice in a row would have to wait
 * for its own count to be stored, so every other one is counted apart.
 */
internal func count_bytes[data: slice[u8], freqs: mut slice[u32]] {
    mut others: array[u32, 256];
    expr n     = data.len as i64;
    mut k: i64 = 0;
    if[n >= 8 && freqs.len >= 256] {
        @unsafe {
            expr data_at  = bitcast[addr[data[0]], i64];
            expr freq_at  = bitcast[addr[freqs[0]], i64];
            expr other_at = bitcast[addr[others[0]], i64];
            limit[k +% 8 <= n] {
                expr word         = peek64[data_at +% k];
                expr a            = raw_at[freq_at +% (((word & 255) << 2) as[truncate, i64])];
                set deref[a, u32] = deref[a, u32] +% 1;
                expr b            = raw_at[other_at +% ((((word >> 8) & 255) << 2) as[truncate, i64])];
                set deref[b, u32] = deref[b, u32] +% 1;
                expr c            = raw_at[freq_at +% ((((word >> 16) & 255) << 2) as[truncate, i64])];
                set deref[c, u32] = deref[c, u32] +% 1;
                expr d            = raw_at[other_at +% ((((word >> 24) & 255) << 2) as[truncate, i64])];
                set deref[d, u32] = deref[d, u32] +% 1;
                expr e            = raw_at[freq_at +% ((((word >> 32) & 255) << 2) as[truncate, i64])];
                set deref[e, u32] = deref[e, u32] +% 1;
                expr f            = raw_at[other_at +% ((((word >> 40) & 255) << 2) as[truncate, i64])];
                set deref[f, u32] = deref[f, u32] +% 1;
                expr g            = raw_at[freq_at +% ((((word >> 48) & 255) << 2) as[truncate, i64])];
                set deref[g, u32] = deref[g, u32] +% 1;
                expr h            = raw_at[other_at +% (((word >> 56) << 2) as[truncate, i64])];
                set deref[h, u32] = deref[h, u32] +% 1;
                set k             = k +% 8;
            };
        };
    };
    limit[k < n] {
        set freqs[data[k]] += 1;
        set k += 1;
    };
    over[s = 0 until 256] { set freqs[s] = freqs[s] +% others[s]; };
}

// Write the literals with a code of their own: description and streams, at
// dst[at..]. Returns where they end, or -1 if that takes too much room.
internal func encode_literals[data: slice[u8], four: bool, dst: mut slice[u8], at: i64] return[i64] {
    mut freqs: array[u32, 256];
    count_bytes[data, freqs[..]];
    mut lens: array[u8, 256];
    if[prefix::lengths[freqs[..], MAX_CODE_BITS, lens[..]] < 2] { return 0 - 1; };
    mut log: i64 = 0;
    mut n: i64   = 0;
    over[s = 0 until 256] {
        expr l = lens[s] as i64;
        if[l != 0] { set n = s + 1; };
        if[l > log] { set log = l; };
    };
    // the code space is handed out from the lightest weight up
    mut start: array[i64, 17];
    over[s = 0 until n] {
        expr l = lens[s] as i64;
        if[l != 0] { set start[log + 2 - l] += 1; };
    };
    over[w = 1 until 16] {
        set start[w + 1] = start[w] + (start[w + 1] << (w - 1));
    };
    mut weights: array[u8, 256];
    mut cells: array[u64, 256]; // see write_stream
    over[s = 0 until n] {
        expr l = lens[s] as i64;
        if[l != 0] {
            expr w         = log + 1 - l;
            set weights[s] = w as u8;
            set cells[s]   = (((start[w] >> (w - 1)) as u64) << ((64 - l) as u64)) | (l as u64);
            set start[w] += 1 << (w - 1);
        };
    };
    mut p = write_weights[weights[0 until n - 1], dst, at];
    if[p < 0] { return 0 - 1; };
    if[!four] { return write_stream[data, cells[..], dst, p]; };
    expr table = p;
    if[p + 6 > (dst.len as i64)] { return 0 - 1; };
    set p += 6;
    expr len = ((data.len as i64) + 3) / 4;
    over[k = 0 until 4] {
        expr stop = if_less[(k + 1) * len, data.len as i64];
        expr end  = write_stream[data[k * len until stop], cells[..], dst, p];
        if[end < 0 || end - p > 65535] { return 0 - 1; };
        if[k < 3] { store16[dst, table + k * 2, (end - p) as u32]; };
        set p = end;
    };
    return p;
}
