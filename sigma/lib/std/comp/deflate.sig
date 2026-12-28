/*
 * std/comp/deflate — RFC 1951 DEFLATE codecs.
 *
 * The slice decoder supports stored, fixed-Huffman and dynamic-Huffman
 * blocks. The IO decoder uses a caller-provided circular history window and
 * flushes decoded bytes to a writer. The fixed-Huffman encoder emits one
 * block for the slice API or appends independent chunks to a persistent IO
 * bit writer. All working storage is explicit; no hidden heap is used.
 */

mode[functional];

use[std::comp::error];
use[std::comp::bitstream];
use[std::comp::checksum];
use[std::comp::huffman];
use[std::comp::inflate as blocks];
use[LENGTH_BASE, LENGTH_EXTRA from std::comp::inflate];
use[copy_bytes, if_less from std::comp::wire];
use[std::io::writer];

expr DIST_BASE: array[i64, 30] = [
    1,
    2,
    3,
    4,
    5,
    7,
    9,
    13,
    17,
    25,
    33,
    49,
    65,
    97,
    129,
    193,
    257,
    385,
    513,
    769,
    1025,
    1537,
    2049,
    3073,
    4097,
    6145,
    8193,
    12289,
    16385,
    24577,
];

expr DIST_EXTRA: array[i64, 30] = [
    0,
    0,
    0,
    0,
    1,
    1,
    2,
    2,
    3,
    3,
    4,
    4,
    5,
    5,
    6,
    6,
    7,
    7,
    8,
    8,
    9,
    9,
    10,
    10,
    11,
    11,
    12,
    12,
    13,
    13,
];

expr CODE_ORDER: array[i64, 19] = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15];

// which checksums of its output a StreamOutput keeps
const NO_SUM: i64 = 0;
const CRC32: i64  = 1;
const ADLER: i64  = 2;

/*
 * A fixed-size circular history window that forwards decoded output to an
 * std::io writer whenever it is full. What it held remains available for LZ77
 * back-references after a flush, so output size is independent of memory
 * usage.
 */
store StreamOutput {
    sink:          writer::writer;
    mut window:    mut slice[u8];
    window_size:   i64;
    sums:          i64;
    mut write_pos: i64; // below window_size: the window is flushed when full
    mut pending:   i64; // bytes before write_pos that are not written yet
    mut total:     i64;
    mut crc:       u32; // of what is written, as is adler
    mut adler:     u32;

    op flush[self: StreamOutput] return[i64!error::CompError] {
        if[self.pending == 0] {
            return Ok[0];
        };
        expr part = self.waiting[];
        if[(self.sums & CRC32) != 0] { set self.crc = checksum::crc32_update[self.crc, part]; };
        if[(self.sums & ADLER) != 0] { set self.adler = checksum::adler32_update[self.adler, part]; };
        @unsafe {
            match self.sink.write_all[bitcast[addr[part[0]], i64], self.pending] {
                Ok[n] => {},
                Err[e] => { return Err[error::CompError.Io]; },
            };
        };
        expr written     = self.pending;
        set self.pending = 0;
        return Ok[written];
    }

    private op waiting[self: StreamOutput] return[slice[u8]] {
        return self.window[self.write_pos - self.pending until self.write_pos];
    }

    private op check_window[self: StreamOutput] return[i64!error::CompError] {
        if[self.window_size < 256 || self.window_size > 32768 ||
            (self.window.len as i64) < self.window_size] {
            return Err[error::CompError.WindowTooLarge];
        };
        return Ok[0];
    }

    // n bytes more are in the window, which has room for them
    private op advance[self: StreamOutput, n: i64] return[i64!error::CompError] {
        set self.write_pos += n;
        set self.pending += n;
        set self.total += n;
        if[self.write_pos == self.window_size] {
            self.flush[]?;
            set self.write_pos = 0;
        };
        return Ok[self.total];
    }

    op put_byte[self: StreamOutput, value: u8] return[i64!error::CompError] {
        self.check_window[]?;
        set self.window[self.write_pos] = value;
        return self.advance[1];
    }

    op put_bytes[self: StreamOutput, data: slice[u8]] return[i64!error::CompError] {
        self.check_window[]?;
        expr n = data.len as i64;
        mut at = 0;
        limit[at < n] {
            mut part = self.window_size - self.write_pos;
            if[part > n - at] { set part = n - at; };
            copy_bytes[self.window, self.write_pos, data, at, part];
            self.advance[part]?;
            set at += part;
        };
        return Ok[self.total];
    }

    op copy_match[self: StreamOutput, distance: i64, length: i64] return[i64!error::CompError] {
        if[distance < 1 || distance > self.window_size || distance > self.total || length < 3 || length > 258] {
            return Err[error::CompError.CorruptData];
        };
        over[i = 0 until length] {
            mut at = self.write_pos - distance;
            if[at < 0] { set at += self.window_size; };
            self.put_byte[self.window[at]]?;
        };
        return Ok[length];
    }

    // 0 unless this keeps it
    op crc32_value[self: StreamOutput] return[u32] {
        if[(self.sums & CRC32) == 0] { return 0; };
        return checksum::crc32_finish[checksum::crc32_update[self.crc, self.waiting[]]];
    }

    // 0 unless this keeps it
    op adler32_value[self: StreamOutput] return[u32] {
        if[(self.sums & ADLER) == 0] { return 0; };
        return checksum::adler32_update[self.adler, self.waiting[]];
    }
}

// Keeps both checksums; stream_output_with takes less time.
func stream_output_new[sink: writer::writer, window: mut slice[u8], window_size: i64] return[StreamOutput] {
    return stream_output_with[sink, window, window_size, CRC32 | ADLER];
}

func stream_output_with[
    sink: writer::writer,
    window: mut slice[u8],
    window_size: i64,
    sums: i64,
] return[StreamOutput] {
    return StreamOutput[
        sink = sink,
        window = window,
        window_size = window_size,
        sums = sums,
        write_pos = 0,
        pending = 0,
        total = 0,
        crc = checksum::crc32_start[],
        adler = 1,
    ];
}

private func reverse_bits[value: i64, count: i64] return[i64] {
    mut source      = value;
    mut result: i64 = 0;
    over[i = 0 until count] {
        set result = (result << 1) | (source & 1);
        set source = source >> 1;
    };
    return result;
}

private func write_fixed_symbol[bits: bitstream::Writer, symbol: i64] return[i64!error::CompError] {
    if[symbol < 0 || symbol > 287] {
        return Err[error::CompError.CorruptData];
    };
    mut code: i64  = 0;
    mut count: i64 = 0;
    if[symbol <= 143] {
        set code  = 48 + symbol;
        set count = 8;
    } else if[symbol <= 255] {
        set code  = 400 + (symbol - 144);
        set count = 9;
    } else if[symbol <= 279] {
        set code  = symbol - 256;
        set count = 7;
    } else {
        set code  = 192 + (symbol - 280);
        set count = 8;
    };
    return bits.write_bits[reverse_bits[code, count] as u32, count];
}

private func write_length_distance[
    bits: bitstream::Writer,
    length: i64,
    distance: i64,
] return[i64!error::CompError] {
    if[length < 3 || length > 258 || distance < 1 || distance > 32768] {
        return Err[error::CompError.CorruptData];
    };
    mut li: i64 = 0;
    limit[li < 28 && length > LENGTH_BASE[li] + ((1 << LENGTH_EXTRA[li]) - 1)] {
        set li += 1;
    };
    expr lsym = 257 + li;
    write_fixed_symbol[bits, lsym]?;
    expr lextra = LENGTH_EXTRA[li];
    if[lextra > 0] {
        expr lvalue = length - LENGTH_BASE[li];
        bits.write_bits[lvalue as u32, lextra]?;
    };

    mut di: i64 = 0;
    limit[di < 29 && distance > DIST_BASE[di] + ((1 << DIST_EXTRA[di]) - 1)] {
        set di += 1;
    };
    bits.write_bits[reverse_bits[di, 5] as u32, 5]?;
    expr dextra = DIST_EXTRA[di];
    if[dextra > 0] {
        expr dvalue = distance - DIST_BASE[di];
        bits.write_bits[dvalue as u32, dextra]?;
    };
    return Ok[0];
}

private func write_fixed_symbol_stream[bits: bitstream::StreamWriter, symbol: i64] return[i64!error::CompError] {
    if[symbol < 0 || symbol > 287] {
        return Err[error::CompError.CorruptData];
    };
    mut code: i64  = 0;
    mut count: i64 = 0;
    if[symbol <= 143] {
        set code  = 48 + symbol;
        set count = 8;
    } else if[symbol <= 255] {
        set code  = 400 + (symbol - 144);
        set count = 9;
    } else if[symbol <= 279] {
        set code  = symbol - 256;
        set count = 7;
    } else {
        set code  = 192 + (symbol - 280);
        set count = 8;
    };
    return bits.write_bits[reverse_bits[code, count] as u32, count];
}

private func write_length_distance_stream[
    bits: bitstream::StreamWriter,
    length: i64,
    distance: i64,
] return[i64!error::CompError] {
    if[length < 3 || length > 258 || distance < 1 || distance > 32768] {
        return Err[error::CompError.CorruptData];
    };
    mut li: i64 = 0;
    limit[li < 28 && length > LENGTH_BASE[li] + ((1 << LENGTH_EXTRA[li]) - 1)] {
        set li += 1;
    };
    write_fixed_symbol_stream[bits, 257 + li]?;
    expr lextra = LENGTH_EXTRA[li];
    if[lextra > 0] {
        bits.write_bits[(length - LENGTH_BASE[li]) as u32, lextra]?;
    };
    mut di: i64 = 0;
    limit[di < 29 && distance > DIST_BASE[di] + ((1 << DIST_EXTRA[di]) - 1)] {
        set di += 1;
    };
    bits.write_bits[reverse_bits[di, 5] as u32, 5]?;
    expr dextra = DIST_EXTRA[di];
    if[dextra > 0] {
        bits.write_bits[(distance - DIST_BASE[di]) as u32, dextra]?;
    };
    return Ok[0];
}

private func hash3[data: slice[u8], at: i64] return[i64] {
    expr a = data[at] as i64;
    expr b = data[at + 1] as i64;
    expr c = data[at + 2] as i64;
    return ((a * 251 + b) * 251 + c) & 4095;
}

/*
 * Append one fixed-Huffman block to a persistent bit writer. Blocks are
 * independently LZ77-parsed (the table resets per block), but their bits are
 * contiguous, so a caller can stream arbitrarily large inputs with bounded
 * caller-owned chunk buffers.
 */
func compress_block_stream[
    bits: bitstream::StreamWriter,
    src: slice[u8],
    table: mut slice[i64],
    final_block: bool,
] return[i64!error::CompError] {
    if[table.len < 4096] {
        return Err[error::CompError.ScratchTooSmall];
    };
    if[final_block] {
        bits.write_bits[3, 3]?; // BFINAL=1, BTYPE=01
    } else {
        bits.write_bits[2, 3]?; // BFINAL=0, BTYPE=01
    };
    over[i = 0 until 4096] {
        set table[i] = -1;
    };
    expr n                 = src.len as i64;
    mut pos: i64           = 0;
    mut literal_start: i64 = 0;
    limit[pos + 2 < n] {
        expr h             = hash3[src, pos];
        expr candidate     = table[h];
        set table[h]       = pos;
        mut match_len: i64 = 0;
        mut distance: i64  = 0;
        if[candidate >= 0 && pos - candidate <= 32768 &&
            src[candidate] == src[pos] && src[candidate + 1] == src[pos + 1] &&
            src[candidate + 2] == src[pos + 2]] {
            set distance  = pos - candidate;
            set match_len = 3;
            limit[match_len < 258 && pos + match_len < n &&
                src[candidate + match_len] == src[pos + match_len]] {
                set match_len += 1;
            };
        };
        if[match_len >= 3] {
            mut literal = literal_start;
            limit[literal < pos] {
                write_fixed_symbol_stream[bits, src[literal] as i64]?;
                set literal += 1;
            };
            write_length_distance_stream[bits, match_len, distance]?;
            mut inserted: i64 = 1;
            limit[inserted < match_len && pos + inserted + 2 < n] {
                set table[hash3[src, pos + inserted]] = pos + inserted;
                set inserted += 1;
            };
            set pos += match_len;
            set literal_start = pos;
        } else {
            set pos += 1;
        };
    };
    mut literal = literal_start;
    limit[literal < n] {
        write_fixed_symbol_stream[bits, src[literal] as i64]?;
        set literal += 1;
    };
    write_fixed_symbol_stream[bits, 256]?;
    return Ok[n];
}

// Emit one final fixed-Huffman block with a greedy 3-byte hash-chain probe.
// The caller supplies 4096 i64 scratch entries. This encoder favors compact,
// predictable code over optimal parsing; every emitted stream is RFC 1951.
func compress[src: slice[u8], dst: mut slice[u8], table: mut slice[i64]] return[i64!error::CompError] {
    if[table.len < 4096] {
        return Err[error::CompError.ScratchTooSmall];
    };
    mut bits = bitstream::writer_new[dst];
    bits.write_bits[3, 3]?; // BFINAL=1, BTYPE=01 (fixed Huffman)

    over[i = 0 until 4096] {
        set table[i] = -1;
    };
    expr n                 = src.len as i64;
    mut pos: i64           = 0;
    mut literal_start: i64 = 0;
    limit[pos + 2 < n] {
        expr h             = hash3[src, pos];
        expr candidate     = table[h];
        set table[h]       = pos;
        mut match_len: i64 = 0;
        mut distance: i64  = 0;
        if[candidate >= 0 && pos - candidate <= 32768 &&
            src[candidate] == src[pos] && src[candidate + 1] == src[pos + 1] &&
            src[candidate + 2] == src[pos + 2]] {
            set distance  = pos - candidate;
            set match_len = 3;
            limit[match_len < 258 && pos + match_len < n &&
                src[candidate + match_len] == src[pos + match_len]] {
                set match_len += 1;
            };
        };
        if[match_len >= 3] {
            mut literal = literal_start;
            limit[literal < pos] {
                write_fixed_symbol[bits, src[literal] as i64]?;
                set literal += 1;
            };
            write_length_distance[bits, match_len, distance]?;
            mut inserted: i64 = 1;
            limit[inserted < match_len && pos + inserted + 2 < n] {
                set table[hash3[src, pos + inserted]] = pos + inserted;
                set inserted += 1;
            };
            set pos += match_len;
            set literal_start = pos;
        } else {
            set pos += 1;
        };
    };
    mut literal = literal_start;
    limit[literal < n] {
        write_fixed_symbol[bits, src[literal] as i64]?;
        set literal += 1;
    };
    write_fixed_symbol[bits, 256]?;
    bits.align_byte[]?;
    return Ok[bits.position_bytes[]];
}

// Decode literals and length/distance pairs until symbol 256 (end of block).
private func compressed_block[
    bits: bitstream::Reader,
    dst: mut slice[u8],
    start: i64,
    window: i64,
    lit: blocks::Table,
    dist: blocks::Table,
] return[i64!error::CompError] {
    expr cap = dst.len as i64;
    mut c    = blocks::cursor_new[bits.position_bits[], start];
    mut s    = blocks::step_new[];
    limit {
        expr reach = if_less[window, cap];
        expr ended = blocks::run[lit, dist, bits.data, dst, c, reach, false];
        bits.seek_bits[c.bit_at];
        if[ended] { return Ok[c.out_at]; };

        expr kind = blocks::step[lit, dist, blocks::bits_from[bits.data, c.bit_at], bits.remaining_bits[], s];
        set c.bit_at += s.taken;
        if[kind == blocks::MORE] { return Err[error::CompError.Truncated]; };
        if[kind == blocks::BAD] { return Err[error::CompError.CorruptData]; };
        if[kind == blocks::END] {
            bits.seek_bits[c.bit_at];
            return Ok[c.out_at];
        };
        if[kind == blocks::BYTE] {
            if[c.out_at >= cap] { return Err[error::CompError.OutputTooSmall]; };
            set dst[c.out_at] = s.value as u8;
            set c.out_at += 1;
            continue;
        };
        if[s.distance > window] { return Err[error::CompError.WindowTooLarge]; };
        if[s.distance > c.out_at] { return Err[error::CompError.CorruptData]; };
        if[s.value > cap - c.out_at] { return Err[error::CompError.OutputTooSmall]; };
        over[k = c.out_at until c.out_at + s.value] { set dst[k] = dst[k - s.distance]; };
        set c.out_at += s.value;
    };
}

// Parse HLIT/HDIST/HCLEN and construct the two canonical code trees.
private func dynamic_trees[
    bits: bitstream::Reader,
    lit: mut blocks::Table,
    dist: mut blocks::Table,
] return[i64!error::CompError] {
    expr hlit  = (bits.read_bits[5]? as i64) + 257;
    expr hdist = (bits.read_bits[5]? as i64) + 1;
    expr hclen = (bits.read_bits[4]? as i64) + 4;
    if[hlit > 286 || hdist > 32 || hclen > 19] {
        return Err[error::CompError.CorruptData];
    };

    mut cl_lengths: array[u8, 19];
    over[i = 0 until hclen] {
        set cl_lengths[CODE_ORDER[i]] = bits.read_bits[3]? as u8;
    };
    mut cl_tree = huffman::huffman_new[];
    cl_tree.build[cl_lengths[..]]?;

    mut lengths: array[u8, 318];
    expr total  = hlit + hdist;
    mut at: i64 = 0;
    limit[at < total] {
        expr symbol = cl_tree.decode[bits]?;
        if[symbol <= 15] {
            set lengths[at] = symbol as u8;
            set at += 1;
            continue;
        };
        mut repeat: i64 = 0;
        mut value: u8   = 0;
        if[symbol == 16] {
            if[at == 0] {
                return Err[error::CompError.CorruptData];
            };
            set repeat = (bits.read_bits[2]? as i64) + 3;
            set value  = lengths[at - 1];
        } else if[symbol == 17] {
            set repeat = (bits.read_bits[3]? as i64) + 3;
        } else if[symbol == 18] {
            set repeat = (bits.read_bits[7]? as i64) + 11;
        } else {
            return Err[error::CompError.CorruptData];
        };
        if[repeat > total - at] {
            return Err[error::CompError.CorruptData];
        };
        mut j: i64 = 0;
        limit[j < repeat] {
            set lengths[at] = value;
            set at += 1;
            set j += 1;
        };
    };

    if[lengths[256] == 0] {
        return Err[error::CompError.CorruptData];
    };
    lit.build[lengths[0 until (hlit as u64)]]?;

    mut any_distance: bool = false;
    over[i = 0 until hdist] {
        if[lengths[hlit + i] != 0] {
            set any_distance = true;
        };
    };
    if[any_distance] {
        dist.build[lengths[hlit until (total as u64)]]?;
    } else {
        dist.clear[];
    };
    return Ok[total];
}

private func fixed_trees[lit: mut blocks::Table, dist: mut blocks::Table] return[i64!error::CompError] {
    mut lit_lengths: array[u8, 288];
    mut dist_lengths: array[u8, 32];
    over[i = 0 until 144] { set lit_lengths[i] = 8; };
    over[i = 144 until 256] { set lit_lengths[i] = 9; };
    over[i = 256 until 280] { set lit_lengths[i] = 7; };
    over[i = 280 until 288] { set lit_lengths[i] = 8; };
    over[i = 0 until 32] { set dist_lengths[i] = 5; };
    lit.build[lit_lengths[..]]?;
    dist.build[dist_lengths[..]]?;
    return Ok[0];
}

// Inflate one RFC 1951 stream beginning at the reader's current position.
// On success the reader is left just after the final block's end symbol.
func inflate_with_window[
    bits: bitstream::Reader,
    dst: mut slice[u8],
    window: i64,
] return[i64!error::CompError] {
    if[window < 256 || window > 32768] {
        return Err[error::CompError.WindowTooLarge];
    };
    mut out_pos: i64      = 0;
    mut final_block: bool = false;
    mut lit               = blocks::literals_new[];
    mut dist              = blocks::distances_new[];
    limit[!final_block] {
        set final_block = (bits.read_bits[1]? != 0);
        expr kind       = bits.read_bits[2]? as i64;
        if[kind == 0] {
            bits.align_byte[];
            expr length     = bits.read_aligned_u16[]? as i64;
            expr complement = bits.read_aligned_u16[]? as i64;
            if[(length ^^ complement) != 65535] {
                return Err[error::CompError.CorruptData];
            };
            if[length > (dst.len as i64) - out_pos] {
                return Err[error::CompError.OutputTooSmall];
            };
            expr from_at = bits.position_bytes[];
            if[length > (bits.data.len as i64) - from_at] { return Err[error::CompError.Truncated]; };
            copy_bytes[dst, out_pos, bits.data, from_at, length];
            bits.seek_bits[(from_at + length) * 8];
            set out_pos += length;
        } else if[kind == 1] {
            fixed_trees[lit, dist]?;
            set out_pos = compressed_block[bits, dst, out_pos, window, lit, dist]?;
        } else if[kind == 2] {
            dynamic_trees[bits, lit, dist]?;
            set out_pos = compressed_block[bits, dst, out_pos, window, lit, dist]?;
        } else {
            return Err[error::CompError.CorruptData];
        };
    };
    return Ok[out_pos];
}

func inflate[bits: bitstream::Reader, dst: mut slice[u8]] return[i64!error::CompError] {
    return inflate_with_window[bits, dst, 32768];
}

// Decode literals and length/distance pairs directly into the ring window.
private func compressed_block_stream[
    bits: bitstream::StreamReader,
    output: StreamOutput,
    window: i64,
    lit: blocks::Table,
    dist: blocks::Table,
] return[i64!error::CompError] {
    output.check_window[]?;
    mut ring = output.window[0 until output.window_size];
    mut s    = blocks::step_new[];
    limit {
        expr before = output.write_pos;
        mut c       = blocks::cursor_new[bits.bit_at, before];
        expr lap    = output.total >= output.window_size;
        expr ended  = blocks::run[lit, dist, bits.buffer[0 until bits.len], ring, c, window, lap];
        bits.take[c.bit_at - bits.bit_at];
        output.advance[c.out_at - before]?;
        if[ended] { return Ok[output.total]; };

        mut kind = blocks::MORE;
        limit {
            expr there = bits.held_bits[];
            set kind   = blocks::step[lit, dist, blocks::bits_from[bits.buffer[0 until bits.len], bits.bit_at], there, s];
            if[kind != blocks::MORE] { break; };
            if[!bits.need[there + 1]?] { return Err[error::CompError.Truncated]; };
        };
        bits.take[s.taken];
        if[kind == blocks::BAD] { return Err[error::CompError.CorruptData]; };
        if[kind == blocks::END] { return Ok[output.total]; };
        if[kind == blocks::BYTE] {
            output.put_byte[s.value as u8]?;
            continue;
        };
        if[s.distance > window] { return Err[error::CompError.WindowTooLarge]; };
        output.copy_match[s.distance, s.value]?;
    };
}

// Build the literal/length and distance trees from a dynamic block header.
private func dynamic_trees_stream[
    bits: bitstream::StreamReader,
    lit: mut blocks::Table,
    dist: mut blocks::Table,
] return[i64!error::CompError] {
    expr hlit  = (bits.read_bits[5]? as i64) + 257;
    expr hdist = (bits.read_bits[5]? as i64) + 1;
    expr hclen = (bits.read_bits[4]? as i64) + 4;
    if[hlit > 286 || hdist > 32 || hclen > 19] {
        return Err[error::CompError.CorruptData];
    };
    mut cl_lengths: array[u8, 19];
    over[i = 0 until hclen] {
        set cl_lengths[CODE_ORDER[i]] = bits.read_bits[3]? as u8;
    };
    mut cl_tree = huffman::huffman_new[];
    cl_tree.build[cl_lengths[..]]?;
    mut lengths: array[u8, 318];
    expr total  = hlit + hdist;
    mut at: i64 = 0;
    limit[at < total] {
        expr symbol = cl_tree.decode_stream[bits]?;
        if[symbol <= 15] {
            set lengths[at] = symbol as u8;
            set at += 1;
            continue;
        };
        mut repeat: i64 = 0;
        mut value: u8   = 0;
        if[symbol == 16] {
            if[at == 0] {
                return Err[error::CompError.CorruptData];
            };
            set repeat = (bits.read_bits[2]? as i64) + 3;
            set value  = lengths[at - 1];
        } else if[symbol == 17] {
            set repeat = (bits.read_bits[3]? as i64) + 3;
        } else if[symbol == 18] {
            set repeat = (bits.read_bits[7]? as i64) + 11;
        } else {
            return Err[error::CompError.CorruptData];
        };
        if[repeat > total - at] {
            return Err[error::CompError.CorruptData];
        };
        mut j: i64 = 0;
        limit[j < repeat] {
            set lengths[at] = value;
            set at += 1;
            set j += 1;
        };
    };
    if[lengths[256] == 0] {
        return Err[error::CompError.CorruptData];
    };
    lit.build[lengths[0 until (hlit as u64)]]?;
    mut any_distance: bool = false;
    over[i = 0 until hdist] {
        if[lengths[hlit + i] != 0] {
            set any_distance = true;
        };
    };
    if[any_distance] {
        dist.build[lengths[hlit until (total as u64)]]?;
    } else {
        dist.clear[];
    };
    return Ok[total];
}

// Pull a raw RFC 1951 stream from an io reader and push decoded bytes to an
// io writer. Memory usage is the 1 KiB compressed refill buffer plus the
// caller's 32 KiB (or smaller) history window, regardless of output size.
func inflate_stream_with_window[
    bits: bitstream::StreamReader,
    output: StreamOutput,
    window: i64,
] return[i64!error::CompError] {
    if[window < 256 || window > 32768 || output.window_size < window ||
        (output.window.len as i64) < window] {
        return Err[error::CompError.WindowTooLarge];
    };
    mut final_block: bool = false;
    mut lit               = blocks::literals_new[];
    mut dist              = blocks::distances_new[];
    limit[!final_block] {
        set final_block = bits.read_bits[1]? != 0;
        expr kind       = bits.read_bits[2]? as i64;
        if[kind == 0] {
            bits.align_byte[];
            expr length     = bits.read_aligned_u16[]? as i64;
            expr complement = bits.read_aligned_u16[]? as i64;
            if[(length ^^ complement) != 65535] {
                return Err[error::CompError.CorruptData];
            };
            mut left = length;
            limit[left > 0] {
                if[!bits.need[8]?] { return Err[error::CompError.Truncated]; };
                expr n       = if_less[left, bits.held_bits[] >> 3];
                expr from_at = bits.bit_at >> 3;
                output.put_bytes[bits.buffer[from_at until from_at + n]]?;
                bits.take[n * 8];
                set left -= n;
            };
        } else if[kind == 1] {
            fixed_trees[lit, dist]?;
            compressed_block_stream[bits, output, window, lit, dist]?;
        } else if[kind == 2] {
            dynamic_trees_stream[bits, lit, dist]?;
            compressed_block_stream[bits, output, window, lit, dist]?;
        } else {
            return Err[error::CompError.CorruptData];
        };
    };
    output.flush[]?;
    return Ok[output.total];
}

func inflate_stream[bits: bitstream::StreamReader, output: StreamOutput] return[i64!error::CompError] {
    return inflate_stream_with_window[bits, output, 32768];
}

// Convenience one-shot raw DEFLATE decoder. Wrapper formats should call
// inflate with their own Reader to locate checksums/trailers afterwards.
func decompress[src: slice[u8], dst: mut slice[u8]] return[i64!error::CompError] {
    mut bits = bitstream::reader_new[src];
    match inflate[bits, dst] {
        Ok[n] => { return Ok[n]; },
        Err[e] => { return Err[e]; },
    };
}
