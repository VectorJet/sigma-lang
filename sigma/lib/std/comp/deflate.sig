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
use[std::comp::huffman];
use[std::io::writer];

expr LENGTH_BASE: array[i64, 29] = [
    3,
    4,
    5,
    6,
    7,
    8,
    9,
    10,
    11,
    13,
    15,
    17,
    19,
    23,
    27,
    31,
    35,
    43,
    51,
    59,
    67,
    83,
    99,
    115,
    131,
    163,
    195,
    227,
    258,
];

expr LENGTH_EXTRA: array[i64, 29] = [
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
    2,
    2,
    3,
    3,
    3,
    3,
    4,
    4,
    4,
    4,
    5,
    5,
    5,
    5,
    0,
];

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

/*
 * A fixed-size circular history window that forwards decoded output to an
 * std::io writer as soon as retaining more bytes would overwrite unflushed
 * output. The same window remains available for LZ77 back-references after
 * a flush, so output size is independent of memory usage.
 */
store StreamOutput {
    sink:          writer::writer;
    mut window:    mut slice[u8];
    window_size:   i64;
    mut write_pos: i64;
    mut pending:   i64;
    mut total:     i64;
    mut crc:       u32;
    mut adler_a:   u32;
    mut adler_b:   u32;

    op flush[self: StreamOutput] return[i64!error::CompError] {
        if[self.pending == 0] {
            return Ok[0];
        };
        expr start = (self.write_pos - self.pending + self.window_size) % self.window_size;
        mut first  = self.window_size - start;
        if[self.pending < first] {
            set first = self.pending;
        };
        @unsafe {
            match self.sink.write_all[bitcast[addr[self.window[start]], i64], first] {
                Ok[n] => {},
                Err[e] => { return Err[error::CompError.Io]; },
            };
            expr second = self.pending - first;
            if[second > 0] {
                match self.sink.write_all[bitcast[addr[self.window[0]], i64], second] {
                    Ok[n] => {},
                    Err[e] => { return Err[error::CompError.Io]; },
                };
            };
        };
        expr written     = self.pending;
        set self.pending = 0;
        return Ok[written];
    }

    op put_byte[self: StreamOutput, value: u8] return[i64!error::CompError] {
        if[self.window_size < 256 || self.window_size > 32768 ||
            (self.window.len as i64) < self.window_size] {
            return Err[error::CompError.WindowTooLarge];
        };
        if[self.pending == self.window_size] {
            self.flush[]?;
        };
        set self.window[self.write_pos] = value;
        set self.write_pos              = (self.write_pos + 1) % self.window_size;
        set self.pending += 1;
        set self.total += 1;

        set self.crc = self.crc ^^ (value as u32);
        over[k = 0 until 8] {
            if[(self.crc & 1) != 0] {
                set self.crc = (self.crc >> 1) ^^ 3988292384;
            } else {
                set self.crc = self.crc >> 1;
            };
        };
        set self.adler_a = (self.adler_a +% (value as u32)) % 65521;
        set self.adler_b = (self.adler_b +% self.adler_a) % 65521;
        return Ok[self.total];
    }

    op copy_match[self: StreamOutput, distance: i64, length: i64] return[i64!error::CompError] {
        if[distance < 1 || distance > self.window_size || distance > self.total || length < 3 || length > 258] {
            return Err[error::CompError.CorruptData];
        };
        mut i: i64 = 0;
        limit[i < length] {
            expr at    = (self.write_pos - distance + self.window_size) % self.window_size;
            expr value = self.window[at];
            self.put_byte[value]?;
            set i += 1;
        };
        return Ok[length];
    }

    op crc32_value[self: StreamOutput] return[u32] {
        return self.crc ^^ 4294967295;
    }

    op adler32_value[self: StreamOutput] return[u32] {
        return (self.adler_b << 16) | self.adler_a;
    }
}

func stream_output_new[sink: writer::writer, window: mut slice[u8], window_size: i64] return[StreamOutput] {
    return StreamOutput[
        sink = sink,
        window = window,
        window_size = window_size,
        write_pos = 0,
        pending = 0,
        total = 0,
        crc = 4294967295,
        adler_a = 1,
        adler_b = 0,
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
    lit: huffman::Huffman,
    dist: huffman::Huffman,
] return[i64!error::CompError] {
    mut out_pos = start;
    expr cap    = dst.len as i64;
    limit {
        expr symbol = lit.decode[bits]?;
        if[symbol < 256] {
            if[out_pos >= cap] {
                return Err[error::CompError.OutputTooSmall];
            };
            set dst[out_pos] = symbol as u8;
            set out_pos += 1;
            continue;
        };
        if[symbol == 256] {
            return Ok[out_pos];
        };
        if[symbol < 257 || symbol > 285] {
            return Err[error::CompError.CorruptData];
        };

        expr li        = symbol - 257;
        expr extra_len = LENGTH_EXTRA[li];
        mut length     = LENGTH_BASE[li];
        if[extra_len > 0] {
            set length += bits.read_bits[extra_len]? as i64;
        };

        expr dsym = dist.decode[bits]?;
        if[dsym < 0 || dsym >= 30] {
            return Err[error::CompError.CorruptData];
        };
        expr extra_dist = DIST_EXTRA[dsym];
        mut distance    = DIST_BASE[dsym];
        if[extra_dist > 0] {
            set distance += bits.read_bits[extra_dist]? as i64;
        };
        if[distance > window || distance > 32768] {
            return Err[error::CompError.WindowTooLarge];
        };
        if[distance > out_pos] {
            return Err[error::CompError.CorruptData];
        };
        if[length > cap - out_pos] {
            return Err[error::CompError.OutputTooSmall];
        };
        mut k: i64 = 0;
        limit[k < length] {
            set dst[out_pos + k] = dst[out_pos + k - distance];
            set k += 1;
        };
        set out_pos += length;
    };
}

// Parse HLIT/HDIST/HCLEN and construct the two canonical code trees.
private func dynamic_trees[
    bits: bitstream::Reader,
    lit: mut huffman::Huffman,
    dist: mut huffman::Huffman,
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
    };
    return Ok[total];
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
            mut i: i64 = 0;
            limit[i < length] {
                set dst[out_pos + i] = bits.read_aligned_u8[]?;
                set i += 1;
            };
            set out_pos += length;
        } else if[kind == 1] {
            mut lit_lengths: array[u8, 288];
            mut dist_lengths: array[u8, 32];
            over[i = 0 until 144] { set lit_lengths[i] = 8; };
            over[i = 144 until 256] { set lit_lengths[i] = 9; };
            over[i = 256 until 280] { set lit_lengths[i] = 7; };
            over[i = 280 until 288] { set lit_lengths[i] = 8; };
            over[i = 0 until 32] { set dist_lengths[i] = 5; };
            mut lit  = huffman::huffman_new[];
            mut dist = huffman::huffman_new[];
            lit.build[lit_lengths[..]]?;
            dist.build[dist_lengths[..]]?;
            set out_pos = compressed_block[bits, dst, out_pos, window, lit, dist]?;
        } else if[kind == 2] {
            mut lit  = huffman::huffman_new[];
            mut dist = huffman::huffman_new[];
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
    lit: huffman::Huffman,
    dist: huffman::Huffman,
] return[i64!error::CompError] {
    limit {
        expr symbol = lit.decode_stream[bits]?;
        if[symbol < 256] {
            output.put_byte[symbol as u8]?;
            continue;
        };
        if[symbol == 256] {
            return Ok[output.total];
        };
        if[symbol < 257 || symbol > 285] {
            return Err[error::CompError.CorruptData];
        };
        expr li        = symbol - 257;
        expr extra_len = LENGTH_EXTRA[li];
        mut length     = LENGTH_BASE[li];
        if[extra_len > 0] {
            set length += bits.read_bits[extra_len]? as i64;
        };
        expr dsym = dist.decode_stream[bits]?;
        if[dsym < 0 || dsym >= 30] {
            return Err[error::CompError.CorruptData];
        };
        expr extra_dist = DIST_EXTRA[dsym];
        mut distance    = DIST_BASE[dsym];
        if[extra_dist > 0] {
            set distance += bits.read_bits[extra_dist]? as i64;
        };
        if[distance > window || distance > 32768] {
            return Err[error::CompError.WindowTooLarge];
        };
        output.copy_match[distance, length]?;
    };
}

// Build the literal/length and distance trees from a dynamic block header.
private func dynamic_trees_stream[
    bits: bitstream::StreamReader,
    lit: mut huffman::Huffman,
    dist: mut huffman::Huffman,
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
            mut i: i64 = 0;
            limit[i < length] {
                output.put_byte[bits.read_aligned_u8[]?]?;
                set i += 1;
            };
        } else if[kind == 1] {
            mut lit_lengths: array[u8, 288];
            mut dist_lengths: array[u8, 32];
            over[i = 0 until 144] { set lit_lengths[i] = 8; };
            over[i = 144 until 256] { set lit_lengths[i] = 9; };
            over[i = 256 until 280] { set lit_lengths[i] = 7; };
            over[i = 280 until 288] { set lit_lengths[i] = 8; };
            over[i = 0 until 32] { set dist_lengths[i] = 5; };
            mut lit  = huffman::huffman_new[];
            mut dist = huffman::huffman_new[];
            lit.build[lit_lengths[..]]?;
            dist.build[dist_lengths[..]]?;
            compressed_block_stream[bits, output, window, lit, dist]?;
        } else if[kind == 2] {
            mut lit  = huffman::huffman_new[];
            mut dist = huffman::huffman_new[];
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
