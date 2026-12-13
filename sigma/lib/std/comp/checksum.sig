/*
 * std/comp/checksum — checksums used by compression wire formats.
 *
 * The digest helpers are one-shot and allocation-free. CRC-32 and Adler-32
 * also expose byte-update primitives for bounded-memory streaming codecs.
 * CRCs use reflected polynomials and the conventional initial/final XOR.
 * XXH32/64 follow the reference xxHash algorithms and accept an explicit seed.
 */

mode[functional];

use[std::comp::crc_tables];

const CRC32_IEEE: u32       = 3988292384; // 0xEDB88320
const CRC32_CASTAGNOLI: u32 = 2197175160; // 0x82F63B78

func crc32_poly[data: slice[u8], poly: u32] return[u32] {
    mut crc: u32 = 4294967295;
    over[i = 0 until data.len] {
        set crc = crc ^^ (data[i] as u32);
        over[k = 0 until 8] {
            if[(crc & 1) != 0] {
                set crc = (crc >> 1) ^^ poly;
            } else {
                set crc = crc >> 1;
            };
        };
    };
    return crc ^^ 4294967295;
}

// Incremental CRC-32/CRC-32C primitive. Start with 0xFFFFFFFF and apply
// crc32_finish after the final byte; callers can update one byte at a time.
func crc32_update_byte[crc: u32, value: u8, poly: u32] return[u32] {
    mut next = crc ^^ (value as u32);
    over[k = 0 until 8] {
        if[(next & 1) != 0] {
            set next = (next >> 1) ^^ poly;
        } else {
            set next = next >> 1;
        };
    };
    return next;
}

func crc32_finish[crc: u32] return[u32] {
    return crc ^^ 4294967295;
}

// slicing-by-8 over a running (pre-inverted) state with table t
private func crc_slice8[crc0: u32, data: slice[u8], t: slice[u32]] return[u32] {
    mut crc    = crc0;
    mut i: i64 = 0;
    expr n     = data.len as i64;
    limit[i + 8 <= n] {
        expr lo = crc ^^ ((data[i] as u32) | ((data[i + 1] as u32) << 8) |
            ((data[i + 2] as u32) << 16) | ((data[i + 3] as u32) << 24));
        set crc = t[1792 + (lo & 255) as i64] ^^ t[1536 + ((lo >> 8) & 255) as i64] ^^
            t[1280 + ((lo >> 16) & 255) as i64] ^^ t[1024 + (lo >> 24) as i64] ^^
            t[768 + data[i + 4] as i64] ^^ t[512 + data[i + 5] as i64] ^^
            t[256 + data[i + 6] as i64] ^^ t[data[i + 7] as i64];
        set i += 8;
    };
    limit[i < n] {
        set crc = (crc >> 8) ^^ t[((crc ^^ (data[i] as u32)) & 255) as i64];
        set i += 1;
    };
    return crc;
}

// Streaming CRC-32 (IEEE): feed chunks, starting from crc32_start[].
//   mut c = checksum::crc32_start[];
//   set c = checksum::crc32_update[c, chunk];  ...  checksum::crc32_finish[c]
func crc32_start[] return[u32] {
    return 4294967295;
}

func crc32_update[crc: u32, data: slice[u8]] return[u32] {
    return crc_slice8[crc, data, crc_tables::IEEE[..]];
}

func crc32c_update[crc: u32, data: slice[u8]] return[u32] {
    return crc_slice8[crc, data, crc_tables::CASTAGNOLI[..]];
}

// CRC-32/ISO-HDLC (IEEE), used by gzip, zlib, ZIP and git pack indexes.
func crc32[data: slice[u8]] return[u32] {
    return crc32_finish[crc32_update[4294967295, data]];
}

// CRC-32C (Castagnoli), used by iSCSI, SCTP, ext4, Btrfs and cloud storage APIs.
func crc32c[data: slice[u8]] return[u32] {
    return crc32_finish[crc32c_update[4294967295, data]];
}

// Adler-32 as used by the zlib wrapper (RFC 1950).
func adler32[data: slice[u8]] return[u32] {
    mut a: u32 = 1;
    mut b: u32 = 0;
    over[i = 0 until data.len] {
        set a = (a +% (data[i] as u32)) % 65521;
        set b = (b +% a) % 65521;
    };
    return (b << 16) | a;
}

// Incremental Adler-32 state packed as (b << 16) | a, initialized to 1.
func adler32_update_byte[state: u32, value: u8] return[u32] {
    expr a = ((state & 65535) +% (value as u32)) % 65521;
    expr b = (((state >> 16) & 65535) +% a) % 65521;
    return (b << 16) | a;
}

private func rotl32[x: u32, n: u32] return[u32] {
    return (x << n) | (x >> (32 - n));
}

private func rotl64[x: u64, n: u64] return[u64] {
    return (x << n) | (x >> (64 - n));
}

internal func read_le32[data: slice[u8], at: i64] return[u32] {
    return (data[at] as u32) |
        ((data[at + 1] as u32) << 8) |
        ((data[at + 2] as u32) << 16) |
        ((data[at + 3] as u32) << 24);
}

internal func read_le64[data: slice[u8], at: i64] return[u64] {
    return (read_le32[data, at] as u64) |
        ((read_le32[data, at + 4] as u64) << 32);
}

const XXH32_P1: u32 = 2654435761;
const XXH32_P2: u32 = 2246822519;
const XXH32_P3: u32 = 3266489917;
const XXH32_P4: u32 = 668265263;
const XXH32_P5: u32 = 374761393;

private func xxh32_round[acc: u32, input: u32] return[u32] {
    return rotl32[acc +% (input *% XXH32_P2), 13] *% XXH32_P1;
}

// xxHash 32-bit, seedable (RFC-independent algorithm used by LZ4 frames).
func xxh32[data: slice[u8], seed: u32] return[u32] {
    mut p: i64 = 0;
    mut h: u32 = 0;
    expr n     = data.len as i64;
    if[n >= 16] {
        mut v1 = seed +% XXH32_P1 +% XXH32_P2;
        mut v2 = seed +% XXH32_P2;
        mut v3 = seed;
        mut v4 = seed -% XXH32_P1;
        limit[p <= n - 16] {
            set v1 = xxh32_round[v1, read_le32[data, p]];
            set v2 = xxh32_round[v2, read_le32[data, p + 4]];
            set v3 = xxh32_round[v3, read_le32[data, p + 8]];
            set v4 = xxh32_round[v4, read_le32[data, p + 12]];
            set p += 16;
        };
        set h = rotl32[v1, 1] +% rotl32[v2, 7] +% rotl32[v3, 12] +% rotl32[v4, 18];
    } else {
        set h = seed +% XXH32_P5;
    };
    set h = h +% (data.len as u32);
    limit[p <= n - 4] {
        set h = rotl32[h +% (read_le32[data, p] *% XXH32_P3), 17] *% XXH32_P4;
        set p += 4;
    };
    limit[p < n] {
        set h = rotl32[h +% ((data[p] as u32) *% XXH32_P5), 11] *% XXH32_P1;
        set p += 1;
    };
    set h = h ^^ (h >> 15);
    set h = h *% XXH32_P2;
    set h = h ^^ (h >> 13);
    set h = h *% XXH32_P3;
    return h ^^ (h >> 16);
}

const XXH64_P1: u64 = 11400714785074694791;
const XXH64_P2: u64 = 14029467366897019727;
const XXH64_P3: u64 = 1609587929392839161;
const XXH64_P4: u64 = 9650029242287828579;
const XXH64_P5: u64 = 2870177450012600261;

private func xxh64_round[acc: u64, input: u64] return[u64] {
    return rotl64[acc +% (input *% XXH64_P2), 31] *% XXH64_P1;
}

private func xxh64_merge[acc: u64, value: u64] return[u64] {
    return (acc ^^ xxh64_round[0, value]) *% XXH64_P1 +% XXH64_P4;
}

// xxHash 64-bit, seedable. All arithmetic is explicitly wrapping.
func xxh64[data: slice[u8], seed: u64] return[u64] {
    mut p: i64 = 0;
    mut h: u64 = 0;
    expr n     = data.len as i64;
    if[n >= 32] {
        mut v1 = seed +% XXH64_P1 +% XXH64_P2;
        mut v2 = seed +% XXH64_P2;
        mut v3 = seed;
        mut v4 = seed -% XXH64_P1;
        limit[p <= n - 32] {
            set v1 = xxh64_round[v1, read_le64[data, p]];
            set v2 = xxh64_round[v2, read_le64[data, p + 8]];
            set v3 = xxh64_round[v3, read_le64[data, p + 16]];
            set v4 = xxh64_round[v4, read_le64[data, p + 24]];
            set p += 32;
        };
        set h = rotl64[v1, 1] +% rotl64[v2, 7] +% rotl64[v3, 12] +% rotl64[v4, 18];
        set h = xxh64_merge[h, v1];
        set h = xxh64_merge[h, v2];
        set h = xxh64_merge[h, v3];
        set h = xxh64_merge[h, v4];
    } else {
        set h = seed +% XXH64_P5;
    };
    set h = h +% (data.len as u64);
    limit[p <= n - 8] {
        expr k = xxh64_round[0, read_le64[data, p]];
        set h  = rotl64[h ^^ k, 27] *% XXH64_P1 +% XXH64_P4;
        set p += 8;
    };
    if[p <= n - 4] {
        set h = rotl64[h ^^ ((read_le32[data, p] as u64) *% XXH64_P1), 23] *% XXH64_P2 +% XXH64_P3;
        set p += 4;
    };
    limit[p < n] {
        set h = rotl64[h ^^ ((data[p] as u64) *% XXH64_P5), 11] *% XXH64_P1;
        set p += 1;
    };
    set h = h ^^ (h >> 33);
    set h = h *% XXH64_P2;
    set h = h ^^ (h >> 29);
    set h = h *% XXH64_P3;
    return h ^^ (h >> 32);
}
