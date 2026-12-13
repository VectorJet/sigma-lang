/*
 * std/comp/stream — bounded and incremental std::io reader/writer bridges.
 *
 * The short *_compress / *_decompress functions are one-shot adapters and
 * stage complete input/output in caller slices. The *_io variants use a
 * pull reader, a push writer, a bounded refill buffer, and a caller-owned
 * DEFLATE history window or encoder chunk pair. They work on streams larger
 * than their scratch storage and never allocate implicitly.
 */

mode[functional];

use[std::comp::error];
use[std::comp::deflate];
use[std::comp::gzip];
use[std::comp::zlib];
use[std::comp::checksum];
use[std::comp::bitstream];
use[std::io::reader];
use[std::io::writer];

private func read_all[r: reader::reader, dst: mut slice[u8]] return[i64!error::CompError] {
    expr cap      = dst.len as i64;
    mut used: i64 = 0;
    limit[used < cap] {
        @unsafe {
            match r.read_some[bitcast[addr[dst[used]], i64], cap - used] {
                Ok[n] => {
                    if[n == 0] {
                        return Ok[used];
                    };
                    set used += n;
                },
                Err[e] => { return Err[error::CompError.Io]; },
            };
        };
    };
    // Distinguish an exactly-full stream from one that exceeded the scratch.
    @unsafe {
        mut extra: array[u8, 1];
        match r.read_some[bitcast[addr[extra[0]], i64], 1] {
            Ok[n] => {
                if[n != 0] {
                    return Err[error::CompError.ScratchTooSmall];
                };
            },
            Err[e] => { return Err[error::CompError.Io]; },
        };
    };
    return Ok[used];
}

private func write_all[w: writer::writer, src: slice[u8], count: i64] return[i64!error::CompError] {
    if[count < 0 || count > (src.len as i64)] {
        return Err[error::CompError.CorruptData];
    };
    if[count == 0] {
        return Ok[0];
    };
    @unsafe {
        match w.write_all[bitcast[addr[src[0]], i64], count] {
            Ok[n] => { return Ok[n]; },
            Err[e] => { return Err[error::CompError.Io]; },
        };
    };
}

func deflate_decompress[
    source: reader::reader,
    sink: writer::writer,
    compressed: mut slice[u8],
    output: mut slice[u8],
] return[i64!error::CompError] {
    expr input_len  = read_all[source, compressed]?;
    expr output_len = deflate::decompress[compressed[0 until (input_len as u64)], output]?;
    write_all[sink, output, output_len]?;
    return Ok[output_len];
}

func zlib_decompress[
    source: reader::reader,
    sink: writer::writer,
    compressed: mut slice[u8],
    output: mut slice[u8],
] return[i64!error::CompError] {
    expr input_len  = read_all[source, compressed]?;
    expr output_len = zlib::decompress[compressed[0 until (input_len as u64)], output]?;
    write_all[sink, output, output_len]?;
    return Ok[output_len];
}

func gzip_decompress[
    source: reader::reader,
    sink: writer::writer,
    compressed: mut slice[u8],
    output: mut slice[u8],
] return[i64!error::CompError] {
    expr input_len  = read_all[source, compressed]?;
    expr output_len = gzip::decompress[compressed[0 until (input_len as u64)], output]?;
    write_all[sink, output, output_len]?;
    return Ok[output_len];
}

func deflate_compress[
    source: reader::reader,
    sink: writer::writer,
    input: mut slice[u8],
    compressed: mut slice[u8],
    table: mut slice[i64],
] return[i64!error::CompError] {
    expr input_len  = read_all[source, input]?;
    expr output_len = deflate::compress[input[0 until (input_len as u64)], compressed, table]?;
    write_all[sink, compressed, output_len]?;
    return Ok[output_len];
}

func zlib_compress[
    source: reader::reader,
    sink: writer::writer,
    input: mut slice[u8],
    compressed: mut slice[u8],
    table: mut slice[i64],
] return[i64!error::CompError] {
    expr input_len  = read_all[source, input]?;
    expr output_len = zlib::compress[input[0 until (input_len as u64)], compressed, table]?;
    write_all[sink, compressed, output_len]?;
    return Ok[output_len];
}

func gzip_compress[
    source: reader::reader,
    sink: writer::writer,
    input: mut slice[u8],
    compressed: mut slice[u8],
    table: mut slice[i64],
] return[i64!error::CompError] {
    expr input_len  = read_all[source, input]?;
    expr output_len = gzip::compress[input[0 until (input_len as u64)], compressed, table]?;
    write_all[sink, compressed, output_len]?;
    return Ok[output_len];
}

// Read a little-endian u32 from a pull-based bit reader.
private func read_le32_stream[bits: bitstream::StreamReader] return[u32!error::CompError] {
    expr a = bits.read_aligned_u8[]? as u32;
    expr b = bits.read_aligned_u8[]? as u32;
    expr c = bits.read_aligned_u8[]? as u32;
    expr d = bits.read_aligned_u8[]? as u32;
    return Ok[a | (b << 8) | (c << 16) | (d << 24)];
}

// Read a big-endian u32 from a pull-based bit reader.
private func read_be32_stream[bits: bitstream::StreamReader] return[u32!error::CompError] {
    expr a = bits.read_aligned_u8[]? as u32;
    expr b = bits.read_aligned_u8[]? as u32;
    expr c = bits.read_aligned_u8[]? as u32;
    expr d = bits.read_aligned_u8[]? as u32;
    return Ok[(a << 24) | (b << 16) | (c << 8) | d];
}

private func require_stream_eof[bits: bitstream::StreamReader] return[i64!error::CompError] {
    expr next = bits.read_byte_or_eof[]?;
    if[next >= 0] {
        return Err[error::CompError.CorruptData];
    };
    return Ok[0];
}

// Incremental checksums accumulated while source chunks are encoded.
store EncodeStats {
    mut crc_state:   u32;
    mut adler_state: u32;
    mut total:       i64;

    op update[self: EncodeStats, data: slice[u8]] {
        over[i = 0 until data.len] {
            set self.crc_state   = checksum::crc32_update_byte[self.crc_state, data[i], checksum::CRC32_IEEE];
            set self.adler_state = checksum::adler32_update_byte[self.adler_state, data[i]];
        };
        set self.total += data.len as i64;
    }

    op crc32_value[self: EncodeStats] return[u32] {
        return checksum::crc32_finish[self.crc_state];
    }

    op adler32_value[self: EncodeStats] return[u32] {
        return self.adler_state;
    }
}

func encode_stats_new[] return[EncodeStats] {
    return EncodeStats[crc_state = 4294967295, adler_state = 1, total = 0];
}

private func read_chunk[r: reader::reader, dst: mut slice[u8]] return[i64!error::CompError] {
    @unsafe {
        match r.read_full[bitcast[addr[dst[0]], i64], dst.len as i64] {
            Ok[n] => { return Ok[n]; },
            Err[e] => { return Err[error::CompError.Io]; },
        };
    };
}

// Encode a complete raw DEFLATE stream from two alternating caller-owned
// chunks. A one-chunk lookahead determines BFINAL; each block is fixed-Huffman
// and uses only its own chunk for LZ77 references.
private func compress_blocks_io[
    source: reader::reader,
    bits: bitstream::StreamWriter,
    first: mut slice[u8],
    second: mut slice[u8],
    table: mut slice[i64],
] return[EncodeStats!error::CompError] {
    if[first.len == 0 || second.len != first.len || table.len < 4096] {
        return Err[error::CompError.ScratchTooSmall];
    };
    mut stats           = encode_stats_new[];
    mut first_len       = read_chunk[source, first]?;
    mut second_len      = read_chunk[source, second]?;
    mut use_first: bool = true;
    mut done: bool      = false;
    limit[!done] {
        if[use_first] {
            if[second_len == 0] {
                deflate::compress_block_stream[bits, first[0 until (first_len as u64)], table, true]?;
                stats.update[first[0 until (first_len as u64)]];
                set done = true;
            } else {
                deflate::compress_block_stream[bits, first[0 until (first_len as u64)], table, false]?;
                stats.update[first[0 until (first_len as u64)]];
                set first_len = read_chunk[source, first]?;
                set use_first = false;
            };
        } else {
            if[first_len == 0] {
                deflate::compress_block_stream[bits, second[0 until (second_len as u64)], table, true]?;
                stats.update[second[0 until (second_len as u64)]];
                set done = true;
            } else {
                deflate::compress_block_stream[bits, second[0 until (second_len as u64)], table, false]?;
                stats.update[second[0 until (second_len as u64)]];
                set second_len = read_chunk[source, second]?;
                set use_first  = true;
            };
        };
    };
    return Ok[stats];
}

// Stream fixed-Huffman DEFLATE into a writer. The two non-empty input slices
// must have equal lengths; table needs 4096 i64 entries. Larger chunks improve
// LZ77 matches, while smaller chunks are valid and reduce caller memory.
func deflate_compress_io[
    source: reader::reader,
    sink: writer::writer,
    first: mut slice[u8],
    second: mut slice[u8],
    table: mut slice[i64],
] return[i64!error::CompError] {
    mut bits = bitstream::stream_writer_new[sink];
    compress_blocks_io[source, bits, first, second, table]?;
    return bits.finish[];
}

// Stream a zlib-wrapped DEFLATE stream. The wrapper checksum is accumulated
// as input chunks pass through; encoded DEFLATE blocks remain fixed-Huffman.
func zlib_compress_io[
    source: reader::reader,
    sink: writer::writer,
    first: mut slice[u8],
    second: mut slice[u8],
    table: mut slice[i64],
] return[i64!error::CompError] {
    if[first.len == 0 || second.len != first.len || table.len < 4096] {
        return Err[error::CompError.ScratchTooSmall];
    };
    mut bits = bitstream::stream_writer_new[sink];
    bits.write_aligned_u8[120]?;
    bits.write_aligned_u8[1]?;
    expr stats = compress_blocks_io[source, bits, first, second, table]?;
    bits.align_byte[]?;
    expr adler = stats.adler32_value[];
    bits.write_aligned_u8[(adler >> 24) as u8]?;
    bits.write_aligned_u8[((adler >> 16) & 255) as u8]?;
    bits.write_aligned_u8[((adler >> 8) & 255) as u8]?;
    bits.write_aligned_u8[(adler & 255) as u8]?;
    return bits.finish[];
}

// Stream a single gzip member with an empty optional-header set.
func gzip_compress_io[
    source: reader::reader,
    sink: writer::writer,
    first: mut slice[u8],
    second: mut slice[u8],
    table: mut slice[i64],
] return[i64!error::CompError] {
    if[first.len == 0 || second.len != first.len || table.len < 4096] {
        return Err[error::CompError.ScratchTooSmall];
    };
    mut bits = bitstream::stream_writer_new[sink];
    bits.write_aligned_u8[31]?;
    bits.write_aligned_u8[139]?;
    bits.write_aligned_u8[8]?;
    bits.write_aligned_u8[0]?;
    over[i = 0 until 4] { bits.write_aligned_u8[0]?; };
    bits.write_aligned_u8[0]?;
    bits.write_aligned_u8[255]?;
    expr stats = compress_blocks_io[source, bits, first, second, table]?;
    bits.align_byte[]?;
    expr crc  = stats.crc32_value[];
    expr size = (stats.total & 4294967295) as u32;
    bits.write_aligned_u8[(crc & 255) as u8]?;
    bits.write_aligned_u8[((crc >> 8) & 255) as u8]?;
    bits.write_aligned_u8[((crc >> 16) & 255) as u8]?;
    bits.write_aligned_u8[((crc >> 24) & 255) as u8]?;
    bits.write_aligned_u8[(size & 255) as u8]?;
    bits.write_aligned_u8[((size >> 8) & 255) as u8]?;
    bits.write_aligned_u8[((size >> 16) & 255) as u8]?;
    bits.write_aligned_u8[((size >> 24) & 255) as u8]?;
    return bits.finish[];
}

// Decode raw DEFLATE directly from source to sink. Only the reader's 1 KiB
// refill buffer and the caller's 32 KiB history window are retained.
func deflate_decompress_io[
    source: reader::reader,
    sink: writer::writer,
    window: mut slice[u8],
] return[i64!error::CompError] {
    if[(window.len as i64) < 32768] {
        return Err[error::CompError.ScratchTooSmall];
    };
    mut bits     = bitstream::stream_reader_new[source];
    mut output   = deflate::stream_output_new[sink, window, 32768];
    expr written = deflate::inflate_stream[bits, output]?;
    bits.align_byte[];
    require_stream_eof[bits]?;
    return Ok[written];
}

// Decode one zlib stream from reader to writer, checking the RFC 1950 header,
// advertised history window, and trailing Adler-32 without staging either
// the compressed input or decompressed output.
func zlib_decompress_io[
    source: reader::reader,
    sink: writer::writer,
    window: mut slice[u8],
] return[i64!error::CompError] {
    if[(window.len as i64) < 32768] {
        return Err[error::CompError.ScratchTooSmall];
    };
    mut bits = bitstream::stream_reader_new[source];
    expr cmf = bits.read_aligned_u8[]? as i64;
    expr flg = bits.read_aligned_u8[]? as i64;
    if[(cmf & 15) != 8 || (cmf >> 4) > 7] {
        return Err[error::CompError.UnsupportedVersion];
    };
    if[((cmf << 8) | flg) % 31 != 0] {
        return Err[error::CompError.CorruptData];
    };
    if[(flg & 32) != 0] {
        return Err[error::CompError.InvalidDictionary];
    };
    expr window_size = 1 << ((cmf >> 4) + 8);
    mut output       = deflate::stream_output_new[sink, window, window_size];
    deflate::inflate_stream_with_window[bits, output, window_size]?;
    bits.align_byte[];
    expr expected = read_be32_stream[bits]?;
    if[expected != output.adler32_value[]] {
        return Err[error::CompError.BadChecksum];
    };
    require_stream_eof[bits]?;
    return Ok[output.total];
}

// Decode exactly one gzip member. Optional extra/name/comment/header-CRC
// fields are consumed and checked just as in the slice-based decoder.
func gzip_decompress_io[
    source: reader::reader,
    sink: writer::writer,
    window: mut slice[u8],
] return[i64!error::CompError] {
    if[(window.len as i64) < 32768] {
        return Err[error::CompError.ScratchTooSmall];
    };
    mut bits      = bitstream::stream_reader_new[source];
    mut hcrc: u32 = 4294967295;
    expr id1      = bits.read_aligned_u8[]?;
    set hcrc      = checksum::crc32_update_byte[hcrc, id1, checksum::CRC32_IEEE];
    expr id2      = bits.read_aligned_u8[]?;
    set hcrc      = checksum::crc32_update_byte[hcrc, id2, checksum::CRC32_IEEE];
    if[id1 != 31 || id2 != 139] {
        return Err[error::CompError.CorruptData];
    };
    expr method = bits.read_aligned_u8[]?;
    set hcrc    = checksum::crc32_update_byte[hcrc, method, checksum::CRC32_IEEE];
    if[method != 8] {
        return Err[error::CompError.UnsupportedVersion];
    };
    expr flags = bits.read_aligned_u8[]? as i64;
    set hcrc   = checksum::crc32_update_byte[hcrc, flags as u8, checksum::CRC32_IEEE];
    if[(flags & 224) != 0] {
        return Err[error::CompError.CorruptData];
    };
    over[i = 0 until 6] {
        expr b   = bits.read_aligned_u8[]?;
        set hcrc = checksum::crc32_update_byte[hcrc, b, checksum::CRC32_IEEE];
    };
    if[(flags & 4) != 0] {
        expr lo        = bits.read_aligned_u8[]? as i64;
        set hcrc       = checksum::crc32_update_byte[hcrc, lo as u8, checksum::CRC32_IEEE];
        expr hi        = bits.read_aligned_u8[]? as i64;
        set hcrc       = checksum::crc32_update_byte[hcrc, hi as u8, checksum::CRC32_IEEE];
        expr extra_len = lo | (hi << 8);
        over[i = 0 until extra_len] {
            expr b   = bits.read_aligned_u8[]?;
            set hcrc = checksum::crc32_update_byte[hcrc, b, checksum::CRC32_IEEE];
        };
    };
    if[(flags & 8) != 0] {
        mut done: bool = false;
        limit[!done] {
            expr b   = bits.read_aligned_u8[]?;
            set hcrc = checksum::crc32_update_byte[hcrc, b, checksum::CRC32_IEEE];
            set done = b == 0;
        };
    };
    if[(flags & 16) != 0] {
        mut done: bool = false;
        limit[!done] {
            expr b   = bits.read_aligned_u8[]?;
            set hcrc = checksum::crc32_update_byte[hcrc, b, checksum::CRC32_IEEE];
            set done = b == 0;
        };
    };
    if[(flags & 2) != 0] {
        expr lo            = bits.read_aligned_u8[]? as u32;
        expr hi            = bits.read_aligned_u8[]? as u32;
        expr expected_hcrc = lo | (hi << 8);
        if[(checksum::crc32_finish[hcrc] & 65535) != expected_hcrc] {
            return Err[error::CompError.BadChecksum];
        };
    };
    mut output = deflate::stream_output_new[sink, window, 32768];
    deflate::inflate_stream[bits, output]?;
    bits.align_byte[];
    expr expected_crc  = read_le32_stream[bits]?;
    expr expected_size = read_le32_stream[bits]?;
    if[expected_crc != output.crc32_value[] || expected_size != ((output.total & 4294967295) as u32)] {
        return Err[error::CompError.BadChecksum];
    };
    require_stream_eof[bits]?;
    return Ok[output.total];
}
