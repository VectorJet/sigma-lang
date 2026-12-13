/*
 * std/crypto/hex — lowercase hex encoding and case-insensitive decoding
 * into caller buffers (no allocation).
 *
 *   mut s: array[u8, 64];
 *   expr n = hex::encode[digest[..], s[..]]?;      // 2 * digest.len
 *   expr m = hex::decode["deadbeef", out[..]]?;    // 4
 */

mode[functional];

use[std::core::errors];

expr DIGITS: str = "0123456789abcdef";

func encoded_len[n: i64] return[i64] {
    return n * 2;
}

func encode[src: slice[u8], dst: mut slice[u8]] return[i64!errors::CoreError] {
    if[dst.len < src.len * 2] {
        return Err[errors::CoreError.OutOfBounds];
    };
    over[i = 0 until src.len] {
        set dst[i * 2]     = DIGITS[(src[i] >> 4) as u64];
        set dst[i * 2 + 1] = DIGITS[(src[i] & 15) as u64];
    };
    return Ok[(src.len * 2) as i64];
}

// value of one hex digit, or -1
func digit[c: u8] return[i64] {
    if[c >= 48 && c <= 57] {
        return (c as i64) - 48;
    };
    if[c >= 97 && c <= 102] {
        return (c as i64) - 87;
    };
    if[c >= 65 && c <= 70] {
        return (c as i64) - 55;
    };
    return 0 - 1;
}

func decode[src: str, dst: mut slice[u8]] return[i64!errors::CoreError] {
    expr b = src as slice[u8];
    if[b.len % 2 != 0] {
        return Err[errors::CoreError.InvalidArgument];
    };
    expr n = b.len / 2;
    if[dst.len < n] {
        return Err[errors::CoreError.OutOfBounds];
    };
    over[i = 0 until n] {
        expr hi = digit[b[i * 2]];
        expr lo = digit[b[i * 2 + 1]];
        if[hi < 0 || lo < 0] {
            return Err[errors::CoreError.InvalidArgument];
        };
        set dst[i] = ((hi << 4) | lo) as u8;
    };
    return Ok[n as i64];
}
