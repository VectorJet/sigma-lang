/*
 * std/comp/gzip — RFC 1952 gzip member decoder.
 *
 * Handles the fixed header, FEXTRA, FNAME, FCOMMENT and FHCRC, then validates
 * the DEFLATE payload, CRC-32 and ISIZE trailer. This API decodes one member;
 * concatenated-member iteration and multi-member output are a streaming-layer
 * concern and are not silently treated as one stream.
 */

mode[functional];

use[std::comp::error];
use[std::comp::checksum];
use[read_le32 from std::comp::checksum];
use[std::comp::bitstream];
use[std::comp::deflate];

private func read_le16[src: slice[u8], at: i64] return[i64] {
    return (src[at] as i64) | ((src[at + 1] as i64) << 8);
}

private func put_le32[dst: mut slice[u8], at: i64, value: u32] {
    set dst[at]     = (value & 255) as u8;
    set dst[at + 1] = ((value >> 8) & 255) as u8;
    set dst[at + 2] = ((value >> 16) & 255) as u8;
    set dst[at + 3] = ((value >> 24) & 255) as u8;
}

// Encode one gzip member with the fixed-Huffman DEFLATE encoder and standard
// CRC-32/ISIZE trailer. Optional metadata fields are intentionally omitted.
func compress[src: slice[u8], dst: mut slice[u8], table: mut slice[i64]] return[i64!error::CompError] {
    if[(dst.len as i64) < 18] {
        return Err[error::CompError.OutputTooSmall];
    };
    set dst[0] = 31;
    set dst[1] = 139;
    set dst[2] = 8;
    set dst[3] = 0;
    over[i = 4 until 8] { set dst[i] = 0; };
    set dst[8] = 0;
    set dst[9] = 255;
    match deflate::compress[src, dst[10 until (dst.len - 8)], table] {
        Ok[n] => {
            expr end = 10 + n;
            if[end + 8 > (dst.len as i64)] {
                return Err[error::CompError.OutputTooSmall];
            };
            put_le32[dst, end, checksum::crc32[src]];
            put_le32[dst, end + 4, src.len as u32];
            return Ok[end + 8];
        },
        Err[e] => { return Err[e]; },
    };
}

// Decode one gzip member into dst and verify the member's CRC and size.
func decompress[src: slice[u8], dst: mut slice[u8]] return[i64!error::CompError] {
    expr n = src.len as i64;
    if[n < 18] {
        return Err[error::CompError.Truncated];
    };
    if[src[0] != 31 || src[1] != 139] {
        return Err[error::CompError.CorruptData];
    };
    if[src[2] != 8] {
        return Err[error::CompError.UnsupportedVersion];
    };
    expr flags = src[3] as i64;
    if[(flags & 224) != 0] {
        return Err[error::CompError.CorruptData];
    };

    mut at: i64     = 10;
    expr end_header = n - 8;
    if[(flags & 4) != 0] {
        if[at + 2 > end_header] {
            return Err[error::CompError.Truncated];
        };
        expr extra_len = read_le16[src, at];
        set at += 2;
        if[extra_len > end_header - at] {
            return Err[error::CompError.Truncated];
        };
        set at += extra_len;
    };
    if[(flags & 8) != 0] {
        limit[at < end_header && src[at] != 0] {
            set at += 1;
        };
        if[at >= end_header] {
            return Err[error::CompError.Truncated];
        };
        set at += 1;
    };
    if[(flags & 16) != 0] {
        limit[at < end_header && src[at] != 0] {
            set at += 1;
        };
        if[at >= end_header] {
            return Err[error::CompError.Truncated];
        };
        set at += 1;
    };
    if[(flags & 2) != 0] {
        if[at + 2 > end_header] {
            return Err[error::CompError.Truncated];
        };
        expr want = read_le16[src, at];
        if[(checksum::crc32[src[0 until at]] & 65535) != (want as u32)] {
            return Err[error::CompError.BadChecksum];
        };
        set at += 2;
    };
    if[at >= end_header] {
        return Err[error::CompError.Truncated];
    };

    mut bits     = bitstream::reader_new[src[at until end_header as u64]];
    expr written = deflate::inflate[bits, dst]?;
    bits.align_byte[];
    expr trailer = at + bits.position_bytes[];
    if[trailer + 8 > n] {
        return Err[error::CompError.Truncated];
    };
    if[trailer + 8 < n] {
        return Err[error::CompError.CorruptData];
    };
    if[read_le32[src, trailer] != checksum::crc32[dst[0 until (written as u64)]] ||
        read_le32[src, trailer + 4] != (written as u32)] {
        return Err[error::CompError.BadChecksum];
    };
    return Ok[written];
}
