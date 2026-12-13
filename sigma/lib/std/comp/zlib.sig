/*
 * std/comp/zlib — RFC 1950 zlib wrapper around RFC 1951 DEFLATE.
 *
 * The preset-dictionary flag is recognized and reported as InvalidDictionary;
 * this first API intentionally does not accept caller dictionaries yet.
 * The advertised CINFO window limit is enforced during back-reference decode.
 */

mode[functional];

use[std::comp::error];
use[std::comp::checksum];
use[std::comp::bitstream];
use[std::comp::deflate];

private func read_be32[src: slice[u8], at: i64] return[u32] {
    return ((src[at] as u32) << 24) |
        ((src[at + 1] as u32) << 16) |
        ((src[at + 2] as u32) << 8) |
        (src[at + 3] as u32);
}

private func put_be32[dst: mut slice[u8], at: i64, value: u32] {
    set dst[at]     = ((value >> 24) & 255) as u8;
    set dst[at + 1] = ((value >> 16) & 255) as u8;
    set dst[at + 2] = ((value >> 8) & 255) as u8;
    set dst[at + 3] = (value & 255) as u8;
}

// Encode a zlib stream using the fixed-Huffman DEFLATE encoder.
func compress[src: slice[u8], dst: mut slice[u8], table: mut slice[i64]] return[i64!error::CompError] {
    if[(dst.len as i64) < 8] {
        return Err[error::CompError.OutputTooSmall];
    };
    // CM=8, CINFO=7 (32 KiB window), FLEVEL=0, FCHECK chosen so CMF/FLG % 31 == 0.
    set dst[0] = 120;
    set dst[1] = 1;
    match deflate::compress[src, dst[2 until (dst.len - 4)], table] {
        Ok[n] => {
            expr end = 2 + n;
            if[end + 4 > (dst.len as i64)] {
                return Err[error::CompError.OutputTooSmall];
            };
            put_be32[dst, end, checksum::adler32[src]];
            return Ok[end + 4];
        },
        Err[e] => { return Err[e]; },
    };
}

// Decode exactly one zlib stream, including and checking its Adler-32 trailer.
func decompress[src: slice[u8], dst: mut slice[u8]] return[i64!error::CompError] {
    expr n = src.len as i64;
    if[n < 6] {
        return Err[error::CompError.Truncated];
    };
    expr cmf = src[0] as i64;
    expr flg = src[1] as i64;
    if[(cmf & 15) != 8 || (cmf >> 4) > 7] {
        return Err[error::CompError.UnsupportedVersion];
    };
    if[((cmf << 8) | flg) % 31 != 0] {
        return Err[error::CompError.CorruptData];
    };
    if[(flg & 32) != 0] {
        return Err[error::CompError.InvalidDictionary];
    };

    expr window  = 1 << ((cmf >> 4) + 8);
    mut bits     = bitstream::reader_new[src[2 until (n - 4)]];
    expr written = deflate::inflate_with_window[bits, dst, window]?;
    bits.align_byte[];
    expr trailer = 2 + bits.position_bytes[];
    if[trailer + 4 > n] {
        return Err[error::CompError.Truncated];
    };
    if[trailer + 4 < n] {
        return Err[error::CompError.CorruptData];
    };
    if[read_be32[src, trailer] != checksum::adler32[dst[0 until (written as u64)]]] {
        return Err[error::CompError.BadChecksum];
    };
    return Ok[written];
}
