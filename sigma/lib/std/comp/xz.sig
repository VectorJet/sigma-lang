/*
 * std/comp/xz — the .xz container: blocks of LZMA2, each with a check of its
 * content, and an index of them at the end.
 *
 * Every kind of check is read; CRC-64, the usual one, is written. Filters
 * other than LZMA2 (the BCJ converters and Delta) are not supported.
 */

mode[functional];

use[std::comp::checksum];
use[std::comp::error];
use[std::comp::lzma];
use[std::comp::matcher];
use[std::crypto::sha2];
use[copy_bytes, load16, load32, load64, store32, store64 from std::comp::wire];

const CHECK_NONE: i64   = 0;
const CHECK_CRC32: i64  = 1;
const CHECK_CRC64: i64  = 4;
const CHECK_SHA256: i64 = 10;

const MIN_WORK: i64 = 16384; // for compress

const LZMA2_ID: u8    = 0x21;
const HEADER_LEN: i64 = 12; // and the footer's

const MAGIC: str        = "\xfd7zXZ\x00";
const FOOTER_MAGIC: u32 = 0x5a59; // YZ

// what is known of the blocks, to hold against the index
private store Tally {
    mut blocks: i64;
    mut mixed:  u64; // of the sizes of each block, in order

    op add[self: Tally, packed: i64, plain: i64] {
        set self.blocks += 1;
        set self.mixed = (self.mixed ^^ (packed as u64)) *% 0x9e3779b97f4a7c15;
        set self.mixed = (self.mixed ^^ (self.mixed >> 32) ^^ (plain as u64)) *% 0xc2b2ae3d27d4eb4f;
    }
}

private store Cursor {
    mut at: i64;
}

// up to nine groups of seven bits, lowest first; `c` moves past them
private func read_number[src: slice[u8], c: Cursor, end: i64] return[i64!error::CompError] {
    mut v: i64 = 0;
    over[k = 0 until 9] {
        if[c.at >= end] { return Err[error::CompError.Truncated]; };
        expr b = src[c.at] as i64;
        set c.at += 1;
        set v = v | ((b & 127) << (k * 7));
        if[b < 128] {
            if[b == 0 && k > 0] { return Err[error::CompError.CorruptData]; };
            return Ok[v];
        };
    };
    return Err[error::CompError.CorruptData];
}

private func check_len[kind: i64] return[i64] {
    if[kind == CHECK_NONE] { return 0; };
    return 4 << ((kind - 1) / 3);
}

// Whether the check at src[at..] fits the data. Kinds that nobody has defined
// yet are let through, as the format asks.
private func check_ok[kind: i64, src: slice[u8], at: i64, data: slice[u8]] return[bool] {
    if[kind == CHECK_CRC32] { return load32[src, at] == checksum::crc32[data]; };
    if[kind == CHECK_CRC64] { return load64[src, at] == checksum::crc64[data]; };
    if[kind == CHECK_SHA256] {
        mut h = sha2::sha256_new[];
        mut digest: array[u8, 32];
        h.update[data];
        h.final[digest[..]];
        over[k = 0 until 32] {
            if[digest[k] != src[at + k]] { return false; };
        };
    };
    return true;
}

private func zeros[src: slice[u8], at: i64, end: i64] return[bool] {
    over[k = at until end] {
        if[src[k] != 0] { return false; };
    };
    return true;
}

// Decode a .xz file: one stream, or several with padding between. dst has to
// hold all of the output. Returns the number of bytes written.
func decompress[src: slice[u8], dst: mut slice[u8]] return[i64!error::CompError] {
    expr n         = src.len as i64;
    mut d          = lzma::decoder_new[src];
    mut c          = Cursor[at = 0];
    mut op_at: i64 = 0;
    if[n == 0] { return Err[error::CompError.Truncated]; };
    limit[c.at < n] {
        if[c.at > 0 && n - c.at >= 4 && load32[src, c.at] == 0] {
            set c.at += 4;
            continue;
        };
        set op_at = stream[d, src, c, dst, op_at]?;
    };
    return Ok[op_at];
}

private func stream[
    d: lzma::Decoder,
    src: slice[u8],
    c: Cursor,
    dst: mut slice[u8],
    start: i64,
] return[i64!error::CompError] {
    expr n = src.len as i64;
    if[n - c.at < HEADER_LEN] { return Err[error::CompError.Truncated]; };
    if[src[c.at until c.at + 6] as str != MAGIC] { return Err[error::CompError.CorruptData]; };
    if[load32[src, c.at + 8] != checksum::crc32[src[c.at + 6 until c.at + 8]]] {
        return Err[error::CompError.BadChecksum];
    };
    expr flags = load16[src, c.at + 6];
    expr check = (flags >> 8) as i64;
    if[(flags & 255) != 0 || check > 15] { return Err[error::CompError.UnsupportedVersion]; };
    set c.at += HEADER_LEN;

    mut tally = Tally[blocks = 0, mixed = 0];
    mut op_at = start;
    limit {
        if[c.at >= n] { return Err[error::CompError.Truncated]; };
        if[src[c.at] == 0] { break; };
        set op_at = block[d, src, c, check, tally, dst, op_at]?;
    };

    // the index: the sizes of every block again
    expr index = c.at;
    set c.at += 1;
    expr blocks = read_number[src, c, n]?;
    if[blocks != tally.blocks] { return Err[error::CompError.CorruptData]; };
    mut seen = Tally[blocks = 0, mixed = 0];
    over[k = 0 until blocks] {
        expr packed = read_number[src, c, n]?;
        expr plain  = read_number[src, c, n]?;
        seen.add[packed, plain];
    };
    if[seen.mixed != tally.mixed] { return Err[error::CompError.CorruptData]; };
    expr padded = index + ((c.at - index + 3) & ~3);
    if[n - padded < 4 + HEADER_LEN] { return Err[error::CompError.Truncated]; };
    if[!zeros[src, c.at, padded]] { return Err[error::CompError.CorruptData]; };
    if[load32[src, padded] != checksum::crc32[src[index until padded]]] { return Err[error::CompError.BadChecksum]; };

    expr footer = padded + 4;
    if[load16[src, footer + 10] != FOOTER_MAGIC || load16[src, footer + 8] != flags ||
        ((load32[src, footer + 4] as i64) + 1) * 4 != footer - index] {
        return Err[error::CompError.CorruptData];
    };
    if[load32[src, footer] != checksum::crc32[src[footer + 4 until footer + 10]]] {
        return Err[error::CompError.BadChecksum];
    };
    set c.at = footer + HEADER_LEN;
    return Ok[op_at];
}

private func block[
    d: lzma::Decoder,
    src: slice[u8],
    c: Cursor,
    check: i64,
    tally: Tally,
    dst: mut slice[u8],
    start: i64,
] return[i64!error::CompError] {
    expr n      = src.len as i64;
    expr head   = c.at;
    expr sum_at = head + (src[head] as i64) * 4;
    if[sum_at + 4 > n] { return Err[error::CompError.Truncated]; };
    if[load32[src, sum_at] != checksum::crc32[src[head until sum_at]]] { return Err[error::CompError.BadChecksum]; };
    expr flags = src[head + 1];
    if[(flags & 0x3c) != 0] { return Err[error::CompError.UnsupportedVersion]; };
    set c.at        = head + 2;
    mut packed_size = 0 - 1;
    mut plain_size  = 0 - 1;
    if[(flags & 0x40) != 0] { set packed_size = read_number[src, c, sum_at]?; };
    if[(flags & 0x80) != 0] { set plain_size = read_number[src, c, sum_at]?; };
    if[(flags & 3) != 0] { return Err[error::CompError.UnsupportedVersion]; };
    if[sum_at - c.at < 3] { return Err[error::CompError.CorruptData]; };
    if[src[c.at] != LZMA2_ID] { return Err[error::CompError.UnsupportedVersion]; };
    // the dictionary size tells a decoder what to allocate; dst is ours
    if[src[c.at + 1] != 1 || src[c.at + 2] > 40 || !zeros[src, c.at + 3, sum_at]] {
        return Err[error::CompError.CorruptData];
    };

    expr data   = sum_at + 4;
    set c.at    = data;
    expr op_at  = chunks[d, src, c, dst, start]?;
    expr packed = c.at - data;
    expr plain  = op_at - start;
    if[(packed_size >= 0 && packed_size != packed) || (plain_size >= 0 && plain_size != plain)] {
        return Err[error::CompError.CorruptData];
    };
    expr padded = data + ((packed + 3) & ~3);
    expr sum    = check_len[check];
    if[padded + sum > n] { return Err[error::CompError.Truncated]; };
    if[!zeros[src, c.at, padded]] { return Err[error::CompError.CorruptData]; };
    if[!check_ok[check, src, padded, dst[start until op_at]]] { return Err[error::CompError.BadChecksum]; };
    tally.add[data - head + packed + sum, plain];
    set c.at = padded + sum;
    return Ok[op_at];
}

// The LZMA2 chunks of a block. How far each one resets the decoder is part
// of its first byte.
private func chunks[
    d: lzma::Decoder,
    src: slice[u8],
    c: Cursor,
    dst: mut slice[u8],
    start: i64,
] return[i64!error::CompError] {
    expr n         = src.len as i64;
    mut op_at      = start;
    mut need_dict  = true;
    mut need_props = true;
    mut props      = lzma::read_properties[0]?;
    set d.start    = start;
    limit {
        if[c.at >= n] { return Err[error::CompError.Truncated]; };
        expr control = src[c.at] as i64;
        if[control == 0] {
            set c.at += 1;
            return Ok[op_at];
        };
        if[control == 1 || control >= 0xe0] {
            // the dictionary starts over
            set need_dict = false;
            set d.start   = op_at;
            if[control == 1] { set need_props = true; };
        } elif[need_dict] {
            return Err[error::CompError.CorruptData];
        };
        if[control < 0x80] {
            if[control > 2] { return Err[error::CompError.CorruptData]; };
            if[n - c.at < 3] { return Err[error::CompError.Truncated]; };
            expr len = (((src[c.at + 1] as i64) << 8) | (src[c.at + 2] as i64)) + 1;
            if[len > n - c.at - 3] { return Err[error::CompError.Truncated]; };
            if[len > (dst.len as i64) - op_at] { return Err[error::CompError.OutputTooSmall]; };
            copy_bytes[dst, op_at, src, c.at + 3, len];
            set op_at += len;
            set c.at += 3 + len;
            continue;
        };
        if[n - c.at < 6] { return Err[error::CompError.Truncated]; };
        expr plain  = (((control & 31) << 16) | ((src[c.at + 1] as i64) << 8) | (src[c.at + 2] as i64)) + 1;
        expr packed = (((src[c.at + 3] as i64) << 8) | (src[c.at + 4] as i64)) + 1;
        set c.at += 5;
        if[control >= 0xc0] {
            set props      = lzma::read_properties[src[c.at]]?;
            set need_props = false;
            set c.at += 1;
        } elif[need_props] {
            return Err[error::CompError.CorruptData];
        };
        if[control >= 0xa0] {
            d.reset[props];
        };
        if[packed > n - c.at] { return Err[error::CompError.Truncated]; };
        if[plain > (dst.len as i64) - op_at] { return Err[error::CompError.OutputTooSmall]; };
        d.open[c.at, c.at + packed]?;
        expr stop = op_at + plain;
        set op_at = d.run[dst, op_at, stop]?;
        if[op_at != stop || !d.closed[]] { return Err[error::CompError.CorruptData]; };
        set c.at += packed;
    };
}

// ---- writing ------------------------------------------------------------------

const PLAIN_MAX: i64  = 2097152; // bytes one LZMA2 chunk may stand for
const PACKED_MAX: i64 = 65536;   // and take
const SYMBOL_MAX: i64 = 32;      // more than any one symbol adds to that

// The work that lets compress look back over all of n bytes (at most 64 MiB).
// Anything from MIN_WORK up will do; less of it means a shorter window.
func work_len[n: i64] return[i64] {
    return lzma::work_len[n];
}

// the most that n bytes can take
func max_compressed_len[n: i64] return[i64] {
    return 128 + n + n / 1024;
}

private func put_number[dst: mut slice[u8], c: Cursor, value: i64] {
    mut v = value;
    limit[v >= 128] {
        set dst[c.at] = ((v & 127) | 128) as u8;
        set c.at += 1;
        set v = v >> 7;
    };
    set dst[c.at] = v as u8;
    set c.at += 1;
}

private func pad[dst: mut slice[u8], c: Cursor, start: i64] {
    limit[((c.at - start) & 3) != 0] {
        set dst[c.at] = 0;
        set c.at += 1;
    };
}

/*
 * Encode src as a .xz file of one block with a CRC-64. work holds MIN_WORK
 * entries or more (work_len says what is worth giving), level is 1 (fast) to
 * 9 (small). dst never needs more than max_compressed_len[src.len] bytes.
 */
func compress[src: slice[u8], dst: mut slice[u8], work: mut slice[u32], level: i64] return[i64!error::CompError] {
    matcher::check_input[src, work]?;
    expr n = src.len as i64;
    mut c  = Cursor[at = HEADER_LEN];
    // all that is written around the chunks
    if[(dst.len as i64) < 96] { return Err[error::CompError.OutputTooSmall]; };
    copy_bytes[dst, 0, MAGIC as slice[u8], 0, 6];
    set dst[6] = 0;
    set dst[7] = CHECK_CRC64 as u8;
    store32[dst, 8, checksum::crc32[dst[6 until 8]]];

    mut packed: i64 = 0;
    if[n > 0] {
        // the block header: LZMA2 and its dictionary size
        mut plan   = lzma::plan_new[src, work, level];
        expr block = c.at;
        store64[dst, block, 0];
        set dst[block]     = 2; // (2 + 1) * 4 bytes with the checksum
        set dst[block + 2] = LZMA2_ID;
        set dst[block + 3] = 1;
        mut log            = plan.log;
        if[log < 12] { set log = 12; };
        set dst[block + 4] = ((log - 12) * 2) as u8;
        store32[dst, block + 8, checksum::crc32[dst[block until block + 8]]];
        set c.at = block + 12;
        write_chunks[plan, src, dst, c]?;
        set packed = c.at - block + 8;
        if[(dst.len as i64) - c.at < 64] { return Err[error::CompError.OutputTooSmall]; };
        pad[dst, c, block];
        store64[dst, c.at, checksum::crc64[src]];
        set c.at += 8;
    };

    expr index     = c.at;
    set dst[index] = 0;
    set c.at += 1;
    put_number[dst, c, (n > 0) as i64];
    if[n > 0] {
        put_number[dst, c, packed];
        put_number[dst, c, n];
    };
    pad[dst, c, index];
    store32[dst, c.at, checksum::crc32[dst[index until c.at]]];
    expr footer = c.at + 4;
    store32[dst, footer + 4, ((footer - index) / 4 - 1) as u32];
    set dst[footer + 8]  = 0;
    set dst[footer + 9]  = CHECK_CRC64 as u8;
    set dst[footer + 10] = 89; // YZ
    set dst[footer + 11] = 90;
    store32[dst, footer, checksum::crc32[dst[footer + 4 until footer + 10]]];
    return Ok[footer + HEADER_LEN];
}

private func write_chunks[
    plan: lzma::Plan,
    src: slice[u8],
    dst: mut slice[u8],
    c: Cursor,
] return[bool!error::CompError] {
    expr n    = src.len as i64;
    mut e     = lzma::encoder_new[src, dst];
    mut fresh = true; // nothing has reset the dictionary and properties yet
    mut reset = true;
    limit[plan.at < n] {
        // the head of a chunk is written once its sizes are known
        expr start    = plan.at;
        mut head: i64 = 5;
        if[reset] { set head = 6; };
        expr data = c.at + head;
        if[reset] { e.reset[]; };
        e.open[data];
        mut more = true;
        limit[more && !e.full && plan.at - start <= PLAIN_MAX - lzma::MAX_MATCH && e.pending[data] < PACKED_MAX - SYMBOL_MAX] {
            set more = plan.step[e];
        };
        expr plain  = plan.at - start;
        expr packed = e.close[] - data;
        if[!e.full && packed + 3 < plain] {
            mut control: i64 = 0x80;
            if[reset] { set control = 0xc0; };
            if[fresh] { set control = 0xe0; };
            set dst[c.at]     = (control | ((plain - 1) >> 16)) as u8;
            set dst[c.at + 1] = (((plain - 1) >> 8) & 255) as u8;
            set dst[c.at + 2] = ((plain - 1) & 255) as u8;
            set dst[c.at + 3] = ((packed - 1) >> 8) as u8;
            set dst[c.at + 4] = ((packed - 1) & 255) as u8;
            if[reset] { set dst[c.at + 5] = lzma::PROPERTIES; };
            set c.at  = data + packed;
            set fresh = false;
            set reset = false;
            continue;
        };
        // stored, in pieces of at most 64 KiB
        mut at = start;
        limit[at < plan.at] {
            mut len = plan.at - at;
            if[len > 65536] { set len = 65536; };
            if[len + 3 > (dst.len as i64) - c.at] { return Err[error::CompError.OutputTooSmall]; };
            set dst[c.at] = 2;
            if[fresh] { set dst[c.at] = 1; };
            set dst[c.at + 1] = ((len - 1) >> 8) as u8;
            set dst[c.at + 2] = ((len - 1) & 255) as u8;
            copy_bytes[dst, c.at + 3, src, at, len];
            set c.at += 3 + len;
            set at += len;
            set fresh = false;
        };
        // the state is behind now, and the next chunk starts it over
        set reset = true;
    };
    if[c.at >= (dst.len as i64)] { return Err[error::CompError.OutputTooSmall]; };
    set dst[c.at] = 0;
    set c.at += 1;
    return Ok[true];
}
