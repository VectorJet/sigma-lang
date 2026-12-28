/*
 * std/comp/checksum — checksums used by compression wire formats.
 *
 * The digest helpers are one-shot and allocation-free. CRC-32 and Adler-32
 * also expose byte-update primitives for bounded-memory streaming codecs.
 * CRCs use reflected polynomials and the conventional initial/final XOR.
 * CRC-64 is one-shot only. XXH32/64 follow the reference xxHash algorithms and accept an explicit seed.
 */

mode[functional];

use[std::comp::crc_tables];
use[load32, load64, peek64 from std::comp::wire];
use[raw_at from std::core::memory];

const CRC32_IEEE: u32       = 3988292384; // 0xEDB88320
const CRC32_CASTAGNOLI: u32 = 2197175160; // 0x82F63B78
const CRC64_ECMA: u64       = 0xc96c5795d7870f42;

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
internal func crc_slice8[crc0: u32, data: slice[u8], t: slice[u32]] return[u32] {
    mut crc    = crc0;
    mut i: i64 = 0;
    expr n     = data.len as i64;
    if[n >= 8 && t.len >= 2048] {
        @unsafe {
            // a byte picks one of the 256 in its row, and there are 8 rows
            expr data_at = bitcast[addr[data[0]], i64];
            expr t_at    = bitcast[addr[t[0]], i64];
            limit[i +% 8 <= n] {
                expr w = peek64[data_at +% i] ^^ (crc as u64);
                set crc = cell32[t_at, 1792, w & 255] ^^ cell32[t_at, 1536, (w >> 8) & 255] ^^
                    cell32[t_at, 1280, (w >> 16) & 255] ^^ cell32[t_at, 1024, (w >> 24) & 255] ^^
                    cell32[t_at, 768, (w >> 32) & 255] ^^ cell32[t_at, 512, (w >> 40) & 255] ^^
                    cell32[t_at, 256, (w >> 48) & 255] ^^ cell32[t_at, 0, w >> 56];
                set i = i +% 8;
            };
        };
    };
    limit[i < n] {
        set crc = (crc >> 8) ^^ t[((crc ^^ (data[i] as u32)) & 255) as i64];
        set i += 1;
    };
    return crc;
}

// unsafe: t_at must be the address of more than row + k cells
private isolated @unsafe func cell32[t_at: i64, row: i64, k: u64] return[u32] {
    return deref[raw_at[t_at +% (row << 2) +% ((k << 2) as[truncate, i64])], u32];
}

// unsafe: as cell32
private isolated @unsafe func cell64[t_at: i64, row: i64, k: u64] return[u64] {
    return deref[raw_at[t_at +% (row << 3) +% ((k << 3) as[truncate, i64])], u64];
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
// CRC-64/XZ (ECMA-182, reflected). Its table is made on the spot, so this is
// for whole blocks rather than for a few bytes at a time.
func crc64[data: slice[u8]] return[u64] {
    mut t: array[u64, 4096]; // 16 rows of 256
    over[b = 0 until 256] {
        mut c = b as u64;
        over[k = 0 until 8] { set c = (c >> 1) ^^ ((0 -% (c & 1)) & CRC64_ECMA); };
        set t[b] = c;
    };
    expr n       = data.len as i64;
    mut crc: u64 = 0xffffffffffffffff;
    mut at: i64  = 0;
    if[n >= 4096] {
        over[b = 0 until 3840] {
            set t[256 + b] = (t[b] >> 8) ^^ t[(t[b] & 255) as i64];
        };
        @unsafe {
            // a byte picks one of the 256 in its row
            expr data_at = bitcast[addr[data[0]], i64];
            expr t_at    = bitcast[addr[t[0]], i64];
            limit[at +% 16 <= n] {
                expr v = peek64[data_at +% at] ^^ crc;
                expr w = peek64[data_at +% at +% 8];
                expr a = cell64[t_at, 3840, v & 255] ^^ cell64[t_at, 3584, (v >> 8) & 255] ^^
                    cell64[t_at, 3328, (v >> 16) & 255] ^^ cell64[t_at, 3072, (v >> 24) & 255];
                expr b = cell64[t_at, 2816, (v >> 32) & 255] ^^ cell64[t_at, 2560, (v >> 40) & 255] ^^
                    cell64[t_at, 2304, (v >> 48) & 255] ^^ cell64[t_at, 2048, v >> 56];
                expr c = cell64[t_at, 1792, w & 255] ^^ cell64[t_at, 1536, (w >> 8) & 255] ^^
                    cell64[t_at, 1280, (w >> 16) & 255] ^^ cell64[t_at, 1024, (w >> 24) & 255];
                expr d = cell64[t_at, 768, (w >> 32) & 255] ^^ cell64[t_at, 512, (w >> 40) & 255] ^^
                    cell64[t_at, 256, (w >> 48) & 255] ^^ cell64[t_at, 0, w >> 56];
                set crc = (a ^^ b) ^^ (c ^^ d);
                set at  = at +% 16;
            };
        };
    };
    limit[at < n] {
        set crc = (crc >> 8) ^^ t[((crc ^^ (data[at] as u64)) & 255) as i64];
        set at += 1;
    };
    return crc ^^ 0xffffffffffffffff;
}

func adler32[data: slice[u8]] return[u32] {
    return adler32_update[1, data];
}

// The state after data as well; it starts at 1 and is the checksum so far.
func adler32_update[state: u32, data: slice[u8]] return[u32] {
    mut a  = state & 65535;
    mut b  = state >> 16;
    expr n = data.len as i64;
    mut at = 0;
    limit[at < n] {
        // as many bytes as b can take in 32 bits before it is reduced
        mut stop = at + 5552;
        if[stop > n] { set stop = n; };
        over[i = at until stop] {
            set a = a +% (data[i] as u32);
            set b = b +% a;
        };
        set a  = a % 65521;
        set b  = b % 65521;
        set at = stop;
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
            set v1 = xxh32_round[v1, load32[data, p]];
            set v2 = xxh32_round[v2, load32[data, p + 4]];
            set v3 = xxh32_round[v3, load32[data, p + 8]];
            set v4 = xxh32_round[v4, load32[data, p + 12]];
            set p += 16;
        };
        set h = rotl32[v1, 1] +% rotl32[v2, 7] +% rotl32[v3, 12] +% rotl32[v4, 18];
    } else {
        set h = seed +% XXH32_P5;
    };
    set h = h +% (data.len as u32);
    limit[p <= n - 4] {
        set h = rotl32[h +% (load32[data, p] *% XXH32_P3), 17] *% XXH32_P4;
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
// XXH64 of data that is there bit by bit: `take` with all there is so far as
// often as is useful, then `finish` with all of it.
store Xxh64 {
    seed:     u64;
    mut v1:   u64;
    mut v2:   u64;
    mut v3:   u64;
    mut v4:   u64;
    mut done: i64; // bytes in the sums, a multiple of 32

    op take[self: Xxh64, data: slice[u8]] {
        expr n = data.len as i64;
        mut p  = self.done;
        if[p < 0 || p > n - 32] { return; };
        mut v1 = self.v1;
        mut v2 = self.v2;
        mut v3 = self.v3;
        mut v4 = self.v4;
        // p + 32 <= n holds for every load
        @unsafe {
            expr data_at = bitcast[addr[data[0]], i64];
            limit[p <= n - 32] {
                set v1 = xxh64_round[v1, peek64[data_at +% p]];
                set v2 = xxh64_round[v2, peek64[data_at +% p +% 8]];
                set v3 = xxh64_round[v3, peek64[data_at +% p +% 16]];
                set v4 = xxh64_round[v4, peek64[data_at +% p +% 24]];
                set p  = p +% 32;
            };
        };
        set self.v1   = v1;
        set self.v2   = v2;
        set self.v3   = v3;
        set self.v4   = v4;
        set self.done = p;
    }

    op finish[self: Xxh64, data: slice[u8]] return[u64] {
        self.take[data];
        mut h = self.seed +% XXH64_P5;
        if[self.done > 0] {
            set h = rotl64[self.v1, 1] +% rotl64[self.v2, 7] +% rotl64[self.v3, 12] +% rotl64[self.v4, 18];
            set h = xxh64_merge[h, self.v1];
            set h = xxh64_merge[h, self.v2];
            set h = xxh64_merge[h, self.v3];
            set h = xxh64_merge[h, self.v4];
        };
        return xxh64_end[data, self.done, h];
    }
}

func xxh64_new[seed: u64] return[Xxh64] {
    return Xxh64[
        seed = seed,
        v1 = seed +% XXH64_P1 +% XXH64_P2,
        v2 = seed +% XXH64_P2,
        v3 = seed,
        v4 = seed -% XXH64_P1,
        done = 0,
    ];
}

func xxh64[data: slice[u8], seed: u64] return[u64] {
    mut x = xxh64_new[seed];
    return x.finish[data];
}

// what comes after the last whole 32 bytes, from data[at] on
private func xxh64_end[data: slice[u8], at: i64, sums: u64] return[u64] {
    expr n = data.len as i64;
    mut p  = at;
    mut h  = sums;
    set h  = h +% (data.len as u64);
    limit[p <= n - 8] {
        expr k = xxh64_round[0, load64[data, p]];
        set h  = rotl64[h ^^ k, 27] *% XXH64_P1 +% XXH64_P4;
        set p += 8;
    };
    if[p <= n - 4] {
        set h = rotl64[h ^^ ((load32[data, p] as u64) *% XXH64_P1), 23] *% XXH64_P2 +% XXH64_P3;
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
