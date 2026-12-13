/*
 * std/comp/lz4 — raw LZ4 blocks and the LZ4 frame format.
 *
 * The block decoder writes directly into a caller-owned destination and
 * needs no scratch storage. The greedy block encoder needs a 4096-entry
 * caller-owned i64 hash table. Frame helpers use independent 64 KiB blocks,
 * include the content size and XXH32 content checksum, and never allocate.
 *
 * Raw block format is the LZ4 sequence format (not a frame). Frame format is
 * the standard LZ4 frame descriptor with block independence and 64 KiB blocks.
 */

mode[functional];

use[std::comp::error];
use[std::comp::checksum];
use[read_le32, read_le64 from std::comp::checksum];

const HASH_ENTRIES: i64     = 4096;
const FRAME_BLOCK_MAX: i64  = 65536;
const FRAME_HEADER_LEN: i64 = 15;
const FRAME_DATA_AT: i64    = 19;

private func put_byte[dst: mut slice[u8], at: i64, value: u8] return[bool] {
    if[at < 0 || at >= (dst.len as i64)] {
        return false;
    };
    set dst[at] = value;
    return true;
}

private func emit_byte[dst: mut slice[u8], at: i64, value: u8] return[i64!error::CompError] {
    if[!put_byte[dst, at, value]] {
        return Err[error::CompError.OutputTooSmall];
    };
    return Ok[at + 1];
}

private func emit_length[dst: mut slice[u8], at: i64, length: i64] return[i64!error::CompError] {
    mut p    = at;
    mut left = length;
    limit[left >= 255] {
        set p = emit_byte[dst, p, 255]?;
        set left -= 255;
    };
    set p = emit_byte[dst, p, left as u8]?;
    return Ok[p];
}

private func put_le32[dst: mut slice[u8], at: i64, value: u32] {
    set dst[at]     = (value & 255) as u8;
    set dst[at + 1] = ((value >> 8) & 255) as u8;
    set dst[at + 2] = ((value >> 16) & 255) as u8;
    set dst[at + 3] = (value >> 24) as u8;
}

private func put_le64[dst: mut slice[u8], at: i64, value: u64] {
    put_le32[dst, at, (value & 4294967295) as u32];
    put_le32[dst, at + 4, (value >> 32) as u32];
}

private func hash4[data: slice[u8], at: i64] return[i64] {
    expr v = read_le32[data, at];
    return (((v *% 2654435761) >> 20) & 4095) as i64;
}

// Compress one raw LZ4 block. `table` must contain at least 4096 i64 entries.
// Returns the number of compressed bytes. The encoder leaves the last five
// source bytes literal, as required for interoperable LZ4 block endings.
func compress_block[src: slice[u8], dst: mut slice[u8], table: mut slice[i64]] return[i64!error::CompError] {
    if[table.len < HASH_ENTRIES as u64] {
        return Err[error::CompError.ScratchTooSmall];
    };
    expr n      = src.len as i64;
    mut ti: i64 = 0;
    limit[ti < HASH_ENTRIES] {
        set table[ti] = -1;
        set ti += 1;
    };

    mut ip: i64      = 0;
    mut anchor: i64  = 0;
    mut out_pos: i64 = 0;
    // A match must begin at least 12 bytes before the end; the final five
    // bytes are always emitted as literals.
    limit[ip + 12 <= n] {
        expr h            = hash4[src, ip];
        expr ref_at       = table[h];
        set table[h]      = ip;
        mut matched: bool = false;
        if[ref_at >= 0 && ip - ref_at <= 65535 &&
            src[ref_at] == src[ip] && src[ref_at + 1] == src[ip + 1] &&
            src[ref_at + 2] == src[ip + 2] && src[ref_at + 3] == src[ip + 3]] {
            set matched = true;
        };

        if[matched] {
            mut match_len: i64 = 4;
            limit[ip + match_len < n - 5 && src[ref_at + match_len] == src[ip + match_len]] {
                set match_len += 1;
            };

            expr literal_len   = ip - anchor;
            expr match_code    = match_len - 4;
            mut lit_nib: i64   = 15;
            mut match_nib: i64 = 15;
            if[literal_len < 15] { set lit_nib = literal_len; };
            if[match_code < 15] { set match_nib = match_code; };
            set out_pos = emit_byte[dst, out_pos, ((lit_nib << 4) | match_nib) as u8]?;
            if[literal_len >= 15] {
                set out_pos = emit_length[dst, out_pos, literal_len - 15]?;
            };
            mut k: i64 = 0;
            limit[k < literal_len] {
                set out_pos = emit_byte[dst, out_pos, src[anchor + k]]?;
                set k += 1;
            };
            expr offset = ip - ref_at;
            set out_pos = emit_byte[dst, out_pos, (offset & 255) as u8]?;
            set out_pos = emit_byte[dst, out_pos, ((offset >> 8) & 255) as u8]?;
            if[match_code >= 15] {
                set out_pos = emit_length[dst, out_pos, match_code - 15]?;
            };
            set ip += match_len;
            set anchor = ip;
        } else {
            set ip += 1;
        };
    };

    expr literal_len = n - anchor;
    mut lit_nib: i64 = 15;
    if[literal_len < 15] { set lit_nib = literal_len; };
    set out_pos = emit_byte[dst, out_pos, (lit_nib << 4) as u8]?;
    if[literal_len >= 15] {
        set out_pos = emit_length[dst, out_pos, literal_len - 15]?;
    };
    mut k: i64 = 0;
    limit[k < literal_len] {
        set out_pos = emit_byte[dst, out_pos, src[anchor + k]]?;
        set k += 1;
    };
    return Ok[out_pos];
}

// Decompress one raw LZ4 block. Overlapping matches are copied bytewise so
// offsets of 1, 2 and 3 work exactly as the format specifies.
func decompress_block[src: slice[u8], dst: mut slice[u8]] return[i64!error::CompError] {
    expr n           = src.len as i64;
    expr cap         = dst.len as i64;
    mut ip: i64      = 0;
    mut out_pos: i64 = 0;
    limit[ip < n] {
        expr token = src[ip] as i64;
        set ip += 1;
        mut literal_len = token >> 4;
        if[literal_len == 15] {
            mut more: bool = true;
            limit[more] {
                if[ip >= n] {
                    return Err[error::CompError.Truncated];
                };
                expr b = src[ip] as i64;
                set ip += 1;
                set literal_len += b;
                if[b != 255] {
                    set more = false;
                };
            };
        };
        if[literal_len > n - ip] {
            return Err[error::CompError.Truncated];
        };
        if[literal_len > cap - out_pos] {
            return Err[error::CompError.OutputTooSmall];
        };
        mut k: i64 = 0;
        limit[k < literal_len] {
            set dst[out_pos + k] = src[ip + k];
            set k += 1;
        };
        set ip += literal_len;
        set out_pos += literal_len;

        // The final sequence consists only of literals and has no offset.
        if[ip == n] {
            if[out_pos > literal_len && literal_len < 5] {
                return Err[error::CompError.CorruptData];
            };
            return Ok[out_pos];
        };
        if[ip + 2 > n] {
            return Err[error::CompError.Truncated];
        };
        expr offset = (src[ip] as i64) | ((src[ip + 1] as i64) << 8);
        set ip += 2;
        if[offset == 0 || offset > out_pos] {
            return Err[error::CompError.CorruptData];
        };

        mut match_len = (token & 15) + 4;
        if[(token & 15) == 15] {
            mut more: bool = true;
            limit[more] {
                if[ip >= n] {
                    return Err[error::CompError.Truncated];
                };
                expr b = src[ip] as i64;
                set ip += 1;
                set match_len += b;
                if[b != 255] {
                    set more = false;
                };
            };
        };
        if[match_len > cap - out_pos] {
            return Err[error::CompError.OutputTooSmall];
        };
        set k = 0;
        limit[k < match_len] {
            set dst[out_pos + k] = dst[out_pos + k - offset];
            set k += 1;
        };
        set out_pos += match_len;
        if[ip == n] {
            return Err[error::CompError.CorruptData];
        };
    };
    return Ok[out_pos];
}

// Encode a single-block LZ4 frame with content size and content checksum.
// Frames are limited to 64 KiB here; larger inputs should be split by a
// streaming layer into independent frames until multi-block streaming lands.
func compress_frame[src: slice[u8], dst: mut slice[u8], table: mut slice[i64]] return[i64!error::CompError] {
    expr n = src.len as i64;
    if[n > FRAME_BLOCK_MAX] {
        return Err[error::CompError.WindowTooLarge];
    };
    mut min_out = FRAME_DATA_AT + n + 8;
    if[n == 0] {
        set min_out = FRAME_HEADER_LEN + 8;
    };
    if[(dst.len as i64) < min_out] {
        return Err[error::CompError.OutputTooSmall];
    };

    // Magic, FLG=version 01 + independent blocks + content size + content
    // checksum, BD=64 KiB maximum block, then the 64-bit content size.
    set dst[0] = 4;
    set dst[1] = 34;
    set dst[2] = 77;
    set dst[3] = 24;
    set dst[4] = 108;
    set dst[5] = 64;
    put_le64[dst, 6, src.len];
    set dst[14] = ((checksum::xxh32[dst[4 until 14], 0] >> 8) & 255) as u8;

    // An empty frame consists of the end mark directly after the descriptor,
    // followed by the checksum of the empty content (there is no empty block).
    if[n == 0] {
        put_le32[dst, FRAME_HEADER_LEN, 0];
        put_le32[dst, FRAME_HEADER_LEN + 4, checksum::xxh32[src, 0]];
        return Ok[FRAME_HEADER_LEN + 8];
    };

    mut compressed_len: i64 = 0;
    mut use_raw: bool       = false;
    if[n > 0] {
        match compress_block[src, dst[FRAME_DATA_AT until dst.len], table] {
            Ok[m] => {
                set compressed_len = m;
                if[m >= n] {
                    set use_raw = true;
                };
            },
            Err[e] => {
                if[e != error::CompError.OutputTooSmall] {
                    return Err[e];
                };
                set use_raw = true;
            },
        };
    };

    if[use_raw] {
        mut k: i64 = 0;
        limit[k < n] {
            set dst[FRAME_DATA_AT + k] = src[k];
            set k += 1;
        };
        set compressed_len = n;
    };
    mut block_word = compressed_len as u32;
    if[use_raw] {
        set block_word = block_word | 2147483648;
    };
    put_le32[dst, FRAME_HEADER_LEN, block_word];
    expr end_at = FRAME_DATA_AT + compressed_len;
    put_le32[dst, end_at, 0];
    put_le32[dst, end_at + 4, checksum::xxh32[src, 0]];
    return Ok[end_at + 8];
}

// Decode a frame produced by compress_frame, including multi-block frames
// with the same descriptor. Optional descriptor features other than the
// content size/checksum pair are rejected rather than silently ignored.
func decompress_frame[src: slice[u8], dst: mut slice[u8]] return[i64!error::CompError] {
    expr n   = src.len as i64;
    expr cap = dst.len as i64;
    if[n < FRAME_HEADER_LEN + 4] {
        return Err[error::CompError.Truncated];
    };
    if[src[0] != 4 || src[1] != 34 || src[2] != 77 || src[3] != 24] {
        return Err[error::CompError.CorruptData];
    };
    if[src[4] != 108 || src[5] != 64] {
        return Err[error::CompError.UnsupportedVersion];
    };
    expr content_size = read_le64[src, 6];
    if[content_size > (cap as u64)] {
        return Err[error::CompError.OutputTooSmall];
    };
    expr header_hash = (checksum::xxh32[src[4 until 14], 0] >> 8) & 255;
    if[src[14] != (header_hash as u8)] {
        return Err[error::CompError.BadChecksum];
    };

    mut ip: i64      = FRAME_HEADER_LEN;
    mut out_pos: i64 = 0;
    mut ended: bool  = false;
    limit[!ended] {
        if[ip + 4 > n] {
            return Err[error::CompError.Truncated];
        };
        expr block_word = read_le32[src, ip];
        set ip += 4;
        if[block_word == 0] {
            set ended = true;
        } else {
            expr raw       = (block_word & 2147483648) != 0;
            expr block_len = (block_word & 2147483647) as i64;
            if[block_len == 0] {
                return Err[error::CompError.CorruptData];
            };
            if[block_len > FRAME_BLOCK_MAX] {
                return Err[error::CompError.WindowTooLarge];
            };
            if[block_len > n - ip] {
                return Err[error::CompError.Truncated];
            };
            if[raw] {
                if[block_len > cap - out_pos] {
                    return Err[error::CompError.OutputTooSmall];
                };
                mut k: i64 = 0;
                limit[k < block_len] {
                    set dst[out_pos + k] = src[ip + k];
                    set k += 1;
                };
                set out_pos += block_len;
            } else {
                expr wrote = decompress_block[src[ip until ip + block_len], dst[out_pos until cap]]?;
                if[wrote > FRAME_BLOCK_MAX] {
                    return Err[error::CompError.WindowTooLarge];
                };
                set out_pos += wrote;
            };
            set ip += block_len;
        };
    };
    if[ip + 4 > n] {
        return Err[error::CompError.Truncated];
    };
    if[ip + 4 < n] {
        return Err[error::CompError.CorruptData];
    };
    if[(out_pos as u64) != content_size] {
        return Err[error::CompError.CorruptData];
    };
    if[read_le32[src, ip] != checksum::xxh32[dst[0 until out_pos], 0]] {
        return Err[error::CompError.BadChecksum];
    };
    return Ok[out_pos];
}
