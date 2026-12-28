/*
 * std/comp/snappy — Snappy blocks and the Snappy framing format.
 *
 * A block is the length of the data, then literals and back-references with
 * no entropy coding, so it is quick both ways and compresses little. The
 * frame format (.sz files, "x-snappy-framed") cuts the data into chunks of
 * at most 64 KiB, each with a masked CRC-32C of its content.
 *
 * Decoding needs no scratch. Encoding needs a hash table from the caller:
 * at least MIN_WORK u32 entries, and up to 16384 are put to use.
 */

mode[functional];

use[std::comp::error];
use[std::comp::checksum];
use[
    UNALIGNED,
    copy_bytes,
    copy_match,
    if_less,
    load16,
    load32,
    peek32,
    peek64,
    poke64,
    store16,
    store32,
    from std::comp::wire
];
use[std::core::integers];
use[raw_at from std::core::memory];

const MIN_WORK: i64 = 256;

const CHUNK: i64        = 65536;
const MAX_TABLE: i64    = 32768;
private const HASH: u32 = 506832829;
const HIGH_HASH: u64    = 2176830425094160384; // HASH << 32

const CHUNK_COMPRESSED: u8   = 0x00;
const CHUNK_UNCOMPRESSED: u8 = 0x01;
const CHUNK_PADDING: u8      = 0xfe;
const CHUNK_IDENTIFIER: u8   = 0xff;

const IDENTIFIER: str = "\xff\x06\x00\x00sNaPpY";

// the most a block of n bytes can take
func max_compressed_len[n: i64] return[i64] {
    return 32 + n + n / 6;
}

// the most a frame of n bytes can take
func max_frame_len[n: i64] return[i64] {
    return 10 + n + 8 * (n / CHUNK + 1);
}

// The length of the data in a block, which its first bytes give. It is a
// claim: nothing after it has been looked at.
func decompressed_len[src: slice[u8]] return[i64!error::CompError] {
    mut head = cursor[at = 0];
    return read_varint[src, head];
}

private store cursor {
    mut at: i64;
}

// a 32-bit varint at c, which moves past it
private func read_varint[src: slice[u8], c: cursor] return[i64!error::CompError] {
    mut value: i64 = 0;
    over[i = 0 until 5] {
        if[c.at >= (src.len as i64)] {
            return Err[error::CompError.Truncated];
        };
        expr b = src[c.at] as i64;
        set c.at += 1;
        set value = value | ((b & 127) << (i * 7));
        if[b < 128] {
            if[value > 4294967295] {
                return Err[error::CompError.CorruptData];
            };
            return Ok[value];
        };
    };
    return Err[error::CompError.CorruptData];
}

// ---- blocks -------------------------------------------------------------------

// how far from the ends of src and of the output unpack_inside stays
private const READ_ROOM: i64  = 80;
private const WRITE_ROOM: i64 = 96;

/*
 * What a tag says: its length in the low byte, how far the next tag is in the
 * second, and above them the part of the distance that is in it. A literal has
 * a distance of 256 here, which is not used. 0 for the long literals and the
 * copies with a distance of 32 bits.
 */
private expr TAGS: array[u32, 256] = [
    0x1000201,
    0x0000204,
    0x0000301,
    0x0000000,
    0x1000302,
    0x0000205,
    0x0000302,
    0x0000000,
    0x1000403,
    0x0000206,
    0x0000303,
    0x0000000,
    0x1000504,
    0x0000207,
    0x0000304,
    0x0000000,
    0x1000605,
    0x0000208,
    0x0000305,
    0x0000000,
    0x1000706,
    0x0000209,
    0x0000306,
    0x0000000,
    0x1000807,
    0x000020a,
    0x0000307,
    0x0000000,
    0x1000908,
    0x000020b,
    0x0000308,
    0x0000000,
    0x1000a09,
    0x1000204,
    0x0000309,
    0x0000000,
    0x1000b0a,
    0x1000205,
    0x000030a,
    0x0000000,
    0x1000c0b,
    0x1000206,
    0x000030b,
    0x0000000,
    0x1000d0c,
    0x1000207,
    0x000030c,
    0x0000000,
    0x1000e0d,
    0x1000208,
    0x000030d,
    0x0000000,
    0x1000f0e,
    0x1000209,
    0x000030e,
    0x0000000,
    0x100100f,
    0x100020a,
    0x000030f,
    0x0000000,
    0x1001110,
    0x100020b,
    0x0000310,
    0x0000000,
    0x1001211,
    0x2000204,
    0x0000311,
    0x0000000,
    0x1001312,
    0x2000205,
    0x0000312,
    0x0000000,
    0x1001413,
    0x2000206,
    0x0000313,
    0x0000000,
    0x1001514,
    0x2000207,
    0x0000314,
    0x0000000,
    0x1001615,
    0x2000208,
    0x0000315,
    0x0000000,
    0x1001716,
    0x2000209,
    0x0000316,
    0x0000000,
    0x1001817,
    0x200020a,
    0x0000317,
    0x0000000,
    0x1001918,
    0x200020b,
    0x0000318,
    0x0000000,
    0x1001a19,
    0x3000204,
    0x0000319,
    0x0000000,
    0x1001b1a,
    0x3000205,
    0x000031a,
    0x0000000,
    0x1001c1b,
    0x3000206,
    0x000031b,
    0x0000000,
    0x1001d1c,
    0x3000207,
    0x000031c,
    0x0000000,
    0x1001e1d,
    0x3000208,
    0x000031d,
    0x0000000,
    0x1001f1e,
    0x3000209,
    0x000031e,
    0x0000000,
    0x100201f,
    0x300020a,
    0x000031f,
    0x0000000,
    0x1002120,
    0x300020b,
    0x0000320,
    0x0000000,
    0x1002221,
    0x4000204,
    0x0000321,
    0x0000000,
    0x1002322,
    0x4000205,
    0x0000322,
    0x0000000,
    0x1002423,
    0x4000206,
    0x0000323,
    0x0000000,
    0x1002524,
    0x4000207,
    0x0000324,
    0x0000000,
    0x1002625,
    0x4000208,
    0x0000325,
    0x0000000,
    0x1002726,
    0x4000209,
    0x0000326,
    0x0000000,
    0x1002827,
    0x400020a,
    0x0000327,
    0x0000000,
    0x1002928,
    0x400020b,
    0x0000328,
    0x0000000,
    0x1002a29,
    0x5000204,
    0x0000329,
    0x0000000,
    0x1002b2a,
    0x5000205,
    0x000032a,
    0x0000000,
    0x1002c2b,
    0x5000206,
    0x000032b,
    0x0000000,
    0x1002d2c,
    0x5000207,
    0x000032c,
    0x0000000,
    0x1002e2d,
    0x5000208,
    0x000032d,
    0x0000000,
    0x1002f2e,
    0x5000209,
    0x000032e,
    0x0000000,
    0x100302f,
    0x500020a,
    0x000032f,
    0x0000000,
    0x1003130,
    0x500020b,
    0x0000330,
    0x0000000,
    0x1003231,
    0x6000204,
    0x0000331,
    0x0000000,
    0x1003332,
    0x6000205,
    0x0000332,
    0x0000000,
    0x1003433,
    0x6000206,
    0x0000333,
    0x0000000,
    0x1003534,
    0x6000207,
    0x0000334,
    0x0000000,
    0x1003635,
    0x6000208,
    0x0000335,
    0x0000000,
    0x1003736,
    0x6000209,
    0x0000336,
    0x0000000,
    0x1003837,
    0x600020a,
    0x0000337,
    0x0000000,
    0x1003938,
    0x600020b,
    0x0000338,
    0x0000000,
    0x1003a39,
    0x7000204,
    0x0000339,
    0x0000000,
    0x1003b3a,
    0x7000205,
    0x000033a,
    0x0000000,
    0x1003c3b,
    0x7000206,
    0x000033b,
    0x0000000,
    0x1003d3c,
    0x7000207,
    0x000033c,
    0x0000000,
    0x0000000,
    0x7000208,
    0x000033d,
    0x0000000,
    0x0000000,
    0x7000209,
    0x000033e,
    0x0000000,
    0x0000000,
    0x700020a,
    0x000033f,
    0x0000000,
    0x0000000,
    0x700020b,
    0x0000340,
    0x0000000,
];

/*
 * Decode elements for as long as they are short ones and nothing they touch
 * is near an edge. Stops before an element that is long, wrong or too close,
 * which is for decompress to deal with; c is then at it. Returns where the
 * output is. Does nothing before there are eight bytes of output.
 *
 * At the top of the loop there are more than READ_ROOM bytes to read and
 * WRITE_ROOM to write. An element takes at most a tag, four bytes and the 64
 * a literal copy reads, and writes at most 8 + 64; its source begins at
 * or after the start of dst.
 */
private func unpack_inside[src: slice[u8], c: cursor, dst: mut slice[u8], op_at: i64, want: i64] return[i64] {
    if[c.at < 0 || op_at < 8 || want > (dst.len as i64) || src.len == 0 || dst.len == 0] { return op_at; };
    @unsafe {
        expr src_at    = bitcast[addr[src[0]], i64];
        expr dst_at    = bitcast[addr[dst[0]], i64];
        expr ip_limit  = src_at +% (src.len as i64) -% READ_ROOM;
        expr out_limit = dst_at +% want -% WRITE_ROOM;
        expr tags_at   = bitcast[addr[TAGS[0]], i64];
        mut ip         = src_at +% c.at;
        mut out        = dst_at +% op_at;
        limit[ip < ip_limit && out < out_limit] {
            expr tag  = deref[raw_at[ip], u8] as i64;
            expr kind = tag & 3;
            expr cell = deref[raw_at[tags_at +% (tag << 2)], u32] as i64;
            if[cell == 0] { break; };
            expr len      = cell & 255;
            expr distance = (cell >> 16) +% ((peek32[ip +% 1] as i64) & ((0xffff00ff0000 >> (kind << 4)) & 0xffff));
            mut at        = out;
            mut from_at   = out -% distance;
            // literals and copies are too well mixed to guess which is next
            if[kind == 0] { set from_at = ip +% 1; };
            // a distance under 8, or one from before dst: out is 8 or more past it
            if[((distance -% 8) as[truncate, u64]) > ((out -% dst_at -% 8) as[truncate, u64]) && kind != 0] {
                if[distance == 0 || distance > out -% dst_at] { break; };
                // eight bytes one by one; from there on a multiple of the
                // distance that is 8 or more reaches no further back
                expr eight = at +% 8;
                limit[at < eight] {
                    set deref[raw_at[at], u8] = deref[raw_at[from_at], u8];
                    set at                    = at +% 1;
                    set from_at               = from_at +% 1;
                };
                set from_at = at -% ((0x0e0c0a0809080800 >> (distance << 3)) & 255);
            };
            set ip                           = ip +% ((cell >> 8) & 255);
            set out                          = out +% len;
            set deref[raw_at[at], u64]       = peek64[from_at];
            set deref[raw_at[at +% 8], u64]  = peek64[from_at +% 8];
            set deref[raw_at[at +% 16], u64] = peek64[from_at +% 16];
            set deref[raw_at[at +% 24], u64] = peek64[from_at +% 24];
            if[len > 32] {
                set deref[raw_at[at +% 32], u64] = peek64[from_at +% 32];
                set deref[raw_at[at +% 40], u64] = peek64[from_at +% 40];
                set deref[raw_at[at +% 48], u64] = peek64[from_at +% 48];
                set deref[raw_at[at +% 56], u64] = peek64[from_at +% 56];
            };
        };
        set c.at = ip -% src_at;
        return out -% dst_at;
    };
}

// Decode one block. Returns the number of bytes written to dst.
func decompress[src: slice[u8], dst: mut slice[u8]] return[i64!error::CompError] {
    mut head  = cursor[at = 0];
    expr want = read_varint[src, head]?;
    mut ip    = head.at;
    expr n    = src.len as i64;
    if[want > (dst.len as i64)] {
        return Err[error::CompError.OutputTooSmall];
    };
    mut op_at: i64 = 0;
    limit[ip < n] {
        if[UNALIGNED && n - ip > READ_ROOM && want - op_at > WRITE_ROOM] {
            set head.at = ip;
            set op_at   = unpack_inside[src, head, dst, op_at, want];
            set ip      = head.at;
        };
        expr tag = src[ip] as i64;
        set ip += 1;
        expr kind = tag & 3;
        if[kind == 0] {
            mut len = (tag >> 2) + 1;
            if[len > 60] {
                expr extra = len - 60;
                if[extra > n - ip] {
                    return Err[error::CompError.Truncated];
                };
                set len = 0;
                over[k = 0 until extra] {
                    set len = len | ((src[ip + k] as i64) << (k * 8));
                };
                set len += 1;
                set ip += extra;
            };
            if[len > n - ip] {
                return Err[error::CompError.Truncated];
            };
            if[len > want - op_at] {
                return Err[error::CompError.CorruptData];
            };
            copy_bytes[dst, op_at, src, ip, len];
            set ip += len;
            set op_at += len;
            continue;
        };
        mut len: i64      = (tag >> 2) + 1;
        mut distance: i64 = 0;
        if[kind == 1] {
            if[ip >= n] {
                return Err[error::CompError.Truncated];
            };
            set len      = ((tag >> 2) & 7) + 4;
            set distance = ((tag >> 5) << 8) | (src[ip] as i64);
            set ip += 1;
        } elif[kind == 2] {
            if[n - ip < 2] {
                return Err[error::CompError.Truncated];
            };
            set distance = load16[src, ip] as i64;
            set ip += 2;
        } else {
            if[n - ip < 4] {
                return Err[error::CompError.Truncated];
            };
            set distance = load32[src, ip] as i64;
            set ip += 4;
        };
        if[distance == 0 || distance > op_at || len > want - op_at] {
            return Err[error::CompError.CorruptData];
        };
        copy_match[dst, op_at, distance, len, want];
        set op_at += len;
    };
    if[op_at != want] {
        return Err[error::CompError.Truncated];
    };
    return Ok[op_at];
}

private func emit_literal[dst: mut slice[u8], at: i64, src: slice[u8], start: i64, len: i64] return[i64] {
    if[len == 0] { return at; };
    expr m = len - 1;
    mut p  = at;
    if[m < 60] {
        set dst[p] = (m << 2) as u8;
        set p += 1;
    } elif[m < 256] {
        set dst[p]     = 60 << 2;
        set dst[p + 1] = m as u8;
        set p += 2;
    } else {
        // a run is never longer than the 64 KiB fragment it is in
        set dst[p] = 61 << 2;
        store16[dst, p + 1, m as u32];
        set p += 3;
    };
    copy_bytes[dst, p, src, start, len];
    return p + len;
}

// `each[4] { ... };` is its block four times over.
syntax stmt each "[" times: expr "]" body: block => repeated;
@comptime func repeated[times: i64, body: code] return[expr] {
    mut all    = @ast {};
    mut k: i64 = 0;
    limit[k < times][k += 1] {
        set all = all ++ @ast {
            if[true] {
                body;
            };
        };
    };
    return all;
}

/*
 * src[start until end], at most 64 KiB, appended to dst at `at`.
 *
 * The table holds 16-bit offsets into the fragment, two to an entry; it only
 * ever holds positions already passed, and a stale 0 is only a bad guess. What
 * the raw loads and stores rest on:
 *   - a search is at ip <= n - 16, a candidate comes before ip, and a hash is
 *     below `slots`;
 *   - literals end at ip, so 16 at a time reads less than 16 past it;
 *   - a copy takes 3 bytes at most for each 4 or more, which also pays for
 *     the head of the literals before it, but for one byte if those are over
 *     60 and two if over 256; so what is written is at most n + n / 64 + 3
 *     bytes, and up to 17 more are scribbled on.
 */
private func compress_fragment[
    src: slice[u8],
    start: i64,
    end: i64,
    dst: mut slice[u8],
    at: i64,
    table: mut slice[u32],
] return[i64] {
    mut slots: i64 = 256;
    mut shift: u32 = 24;
    expr cap       = if_less[(table.len as i64) * 2, MAX_TABLE];
    limit[slots * 2 <= cap && slots < end - start] {
        set slots *= 2;
        set shift -= 1;
    };
    expr used = table[0 until slots / 2]; // a multiple of 128
    @unsafe {
        mut p: i64 = bitcast[addr[used[0]], i64];
        expr stop  = p +% (slots << 1);
        limit[p < stop] {
            poke64[p, 0];
            poke64[p +% 8, 0];
            poke64[p +% 16, 0];
            poke64[p +% 24, 0];
            poke64[p +% 32, 0];
            poke64[p +% 40, 0];
            poke64[p +% 48, 0];
            poke64[p +% 56, 0];
            set p = p +% 64;
        };
    };
    expr n = end - start;
    if[start < 0 || at < 0 || end > (src.len as i64) || n < 32 || (dst.len as i64) - at < n + n / 64 + 24] {
        return emit_literal[dst, at, src, start, n];
    };

    mut anchor: i64 = 0; // offsets into the fragment, all of them
    mut op_at       = at;
    @unsafe {
        expr base_at  = bitcast[addr[src[0]], i64] +% start;
        expr table_at = bitcast[addr[table[0]], i64];
        expr dst_at   = bitcast[addr[dst[0]], i64];
        expr last     = n -% 16;
        mut out       = dst_at +% at;
        mut ip: i64   = 1;
        mut ahead     = peek32[base_at +% 1]; // the four bytes at ip
        limit {
            // the next four bytes that were seen before, at `back`; one by
            // one at first, then faster the longer there are none
            mut back: i64 = 0;
            mut found     = false;
            expr begin    = ip;
            // the first is in a register; then sixteen, four from each word
            limit {
                if[ip > last] { break; };
                expr word            = ahead;
                expr slot            = raw_at[table_at +% ((((word *% HASH) >> shift) as i64) << 1)];
                set back             = deref[slot, u16] as i64;
                set deref[slot, u16] = (ip & 65535) as u16;
                if[peek32[base_at +% back] == word] {
                    set found = true;
                    break;
                };
                set ip    = ip +% 1;
                expr calm = if_less[ip +% 12, last -% 3];
                limit[ip <= calm] {
                    mut four = peek64[base_at +% ip];
                    each[4] {
                        expr slot            = raw_at[table_at +% (((four *% HIGH_HASH) >> (shift +% 32)) << 1) as[truncate, i64]];
                        set back             = deref[slot, u16] as i64;
                        set deref[slot, u16] = (ip & 65535) as u16;
                        if[peek32[base_at +% back] == ((four & 0xffffffff) as u32)] {
                            set found = true;
                            break;
                        };
                        set ip   = ip +% 1;
                        set four = four >> 8;
                    };
                };
                break;
            };
            if[!found] {
                mut skip = 32 +% ip -% begin; // as many more as were looked at
                limit[ip <= last] {
                    expr word            = peek32[base_at +% ip];
                    expr slot            = raw_at[table_at +% ((((word *% HASH) >> shift) as i64) << 1)];
                    set back             = deref[slot, u16] as i64;
                    set deref[slot, u16] = (ip & 65535) as u16;
                    if[peek32[base_at +% back] == word] {
                        set found = true;
                        break;
                    };
                    expr by  = skip >> 5;
                    set ip   = ip +% by;
                    set skip = skip +% by;
                };
                if[!found] { break; };
            };

            // the one to 65535 bytes before it
            expr lit_n = ip -% anchor;
            mut of_at  = base_at +% anchor;
            if[lit_n <= 16] {
                set deref[raw_at[out], u8] = (((lit_n -% 1) << 2) & 255) as u8;
                poke64[out +% 1, peek64[of_at]];
                poke64[out +% 9, peek64[of_at +% 8]];
                set out = out +% 1 +% lit_n;
            } else {
                mut head          = (lit_n -% 1) << 2;
                mut head_len: i64 = 1;
                if[lit_n > 256] {
                    set head     = (61 << 2) | ((lit_n -% 1) << 8);
                    set head_len = 3;
                } elif[lit_n > 60] {
                    set head     = (60 << 2) | ((lit_n -% 1) << 8);
                    set head_len = 2;
                };
                poke64[out, head as[truncate, u64]];
                mut to_at = out +% head_len;
                set out   = to_at +% lit_n;
                limit[to_at < out] {
                    poke64[to_at, peek64[of_at]];
                    poke64[to_at +% 8, peek64[of_at +% 8]];
                    set to_at = to_at +% 16;
                    set of_at = of_at +% 16;
                };
            };

            // the match, and those that come right after it
            limit {
                expr distance = ip -% back;
                mut stop      = ip +% 4;
                mut next: u64 = 0; // five bytes or more from stop on
                mut near      = false;
                if[stop <= last] {
                    // most end within these eight bytes: what comes after is
                    // then in a word loaded already, not one to wait for
                    expr here   = peek64[base_at +% stop];
                    expr after  = peek64[base_at +% stop +% 4];
                    expr differ = here ^^ peek64[base_at +% back +% 4];
                    if[differ != 0] {
                        expr bits = integers::ctz[differ];
                        expr same = bits >> 3;
                        set next  = here;
                        if[(differ & 0xffffffff) == 0] { set next = after; };
                        set next = next >> ((bits & 24) as u64);
                        set stop = stop +% same;
                        set near = true;
                    } else {
                        set stop = stop +% 8;
                    };
                };
                if[!near] {
                    expr far_at = base_at -% distance;
                    limit {
                        if[stop > last] {
                            limit[stop < n &&
                                deref[raw_at[base_at +% stop], u8] == deref[raw_at[base_at +% stop -% distance], u8]] {
                                set stop = stop +% 1;
                            };
                            if[stop <= last] { set next = peek64[base_at +% stop]; };
                            break;
                        };
                        // the word that comes after again from what is loaded
                        expr here   = peek64[base_at +% stop];
                        expr after  = peek64[base_at +% stop +% 4];
                        expr differ = here ^^ peek64[far_at +% stop];
                        if[differ != 0] {
                            expr bits = integers::ctz[differ];
                            set next  = here;
                            if[(differ & 0xffffffff) == 0] { set next = after; };
                            set next = next >> ((bits & 24) as u64);
                            set stop = stop +% (bits >> 3);
                            break;
                        };
                        set stop = stop +% 8;
                    };
                };
                mut len = stop -% ip;
                if[len > 64] {
                    // the last piece is kept at four bytes or more
                    expr piece = ((63 << 2) | 2) | (distance << 8);
                    limit[len >= 68] {
                        poke64[out, piece as[truncate, u64]];
                        set out = out +% 3;
                        set len = len -% 64;
                    };
                    if[len > 64] {
                        expr most = ((59 << 2) | 2) | (distance << 8);
                        poke64[out, most as[truncate, u64]];
                        set out = out +% 3;
                        set len = len -% 60;
                    };
                };
                // either form in one word; only its length depends on which
                mut form          = (((len -% 1) << 2) | 2) | (distance << 8);
                mut form_len: i64 = 3;
                if[len < 12 && distance < 2048] {
                    set form     = ((distance >> 8) << 5) | ((len -% 4) << 2) | 1 | ((distance & 255) << 8);
                    set form_len = 2;
                };
                poke64[out, form as[truncate, u64]];
                set out    = out +% form_len;
                set ip     = stop;
                set anchor = stop;
                if[ip > last] { break; };
                expr before = peek32[base_at +% ip -% 1];
                expr word   = (next & 0xffffffff) as u32;
                set deref[
                    raw_at[table_at +% ((((before *% HASH) >> shift) as i64) << 1)],
                    u16,
                ] = ((ip -% 1) & 65535) as u16;
                // the upper half of `next` falls out of the product by itself
                expr slot            = raw_at[table_at +% (((next *% HIGH_HASH) >> (shift +% 32)) << 1) as[truncate, i64]];
                set back             = deref[slot, u16] as i64;
                set deref[slot, u16] = (ip & 65535) as u16;
                // in a register already, which a load would have to wait for
                set ahead = ((next >> 8) & 0xffffffff) as u32;
                if[peek32[base_at +% back] != word] { break; };
            };
            set ip = ip +% 1;
        };
        set op_at = out -% dst_at;
    };
    return emit_literal[dst, op_at, src, start + anchor, n - anchor];
}

// Encode src as one block. dst must hold max_compressed_len[src.len] bytes.
func compress[src: slice[u8], dst: mut slice[u8], work: mut slice[u32]] return[i64!error::CompError] {
    expr n = src.len as i64;
    if[(work.len as i64) < MIN_WORK] {
        return Err[error::CompError.ScratchTooSmall];
    };
    if[n > 4294967295] {
        return Err[error::CompError.WindowTooLarge];
    };
    if[(dst.len as i64) < max_compressed_len[n]] {
        return Err[error::CompError.OutputTooSmall];
    };
    mut at: i64 = 0;
    mut left    = n;
    limit[left >= 128] {
        set dst[at] = ((left & 127) | 128) as u8;
        set at += 1;
        set left = left >> 7;
    };
    set dst[at] = left as u8;
    set at += 1;

    mut start: i64 = 0;
    limit[start < n] {
        expr end  = if_less[start + CHUNK, n];
        set at    = compress_fragment[src, start, end, dst, at, work];
        set start = end;
    };
    return Ok[at];
}

// ---- frames -------------------------------------------------------------------

private func masked_crc[data: slice[u8]] return[u32] {
    expr crc = checksum::crc32c[data];
    return ((crc >> 15) | (crc << 17)) +% 0xa282ead8;
}

// Encode src as a complete frame. dst must hold max_frame_len[src.len] bytes
// and, past that, nothing: a chunk that does not shrink is stored.
func compress_frame[src: slice[u8], dst: mut slice[u8], work: mut slice[u32]] return[i64!error::CompError] {
    expr n = src.len as i64;
    if[(work.len as i64) < MIN_WORK] {
        return Err[error::CompError.ScratchTooSmall];
    };
    if[(dst.len as i64) < max_frame_len[n]] {
        return Err[error::CompError.OutputTooSmall];
    };
    copy_bytes[dst, 0, IDENTIFIER as slice[u8], 0, 10];
    mut at: i64    = 10;
    mut start: i64 = 0;
    limit[start < n] {
        expr end  = if_less[start + CHUNK, n];
        expr part = src[start until end];
        expr len  = end - start;
        mut kind  = CHUNK_UNCOMPRESSED;
        mut body  = len;
        // the worst case is tried only where it fits
        if[(dst.len as i64) - at - 8 >= max_compressed_len[len]] {
            expr packed = compress[part, dst[at + 8 until dst.len as i64], work]?;
            if[packed < len - len / 8] {
                set kind = CHUNK_COMPRESSED;
                set body = packed;
            };
        };
        if[kind == CHUNK_UNCOMPRESSED] {
            copy_bytes[dst, at + 8, src, start, len];
        };
        store32[dst, at, (kind as u32) | (((body + 4) as u32) << 8)];
        store32[dst, at + 4, masked_crc[part]];
        set at += 8 + body;
        set start = end;
    };
    return Ok[at];
}

// Decode a frame, or several one after another. Returns the number of bytes
// written to dst.
func decompress_frame[src: slice[u8], dst: mut slice[u8]] return[i64!error::CompError] {
    expr n         = src.len as i64;
    mut at: i64    = 0;
    mut op_at: i64 = 0;
    limit[at < n] {
        if[n - at < 4] {
            return Err[error::CompError.Truncated];
        };
        expr kind = src[at];
        expr len  = (load32[src, at] >> 8) as i64;
        if[at == 0 && kind != CHUNK_IDENTIFIER] {
            return Err[error::CompError.CorruptData];
        };
        set at += 4;
        if[len > n - at] {
            return Err[error::CompError.Truncated];
        };
        if[kind == CHUNK_IDENTIFIER] {
            if[len != 6 || src[at until at + 6] as str != "sNaPpY"] {
                return Err[error::CompError.CorruptData];
            };
        } elif[kind == CHUNK_COMPRESSED || kind == CHUNK_UNCOMPRESSED] {
            if[len < 4] {
                return Err[error::CompError.CorruptData];
            };
            expr body      = src[at + 4 until at + len];
            mut wrote: i64 = len - 4;
            if[kind == CHUNK_COMPRESSED] {
                if[decompressed_len[body]? > CHUNK] {
                    return Err[error::CompError.CorruptData];
                };
                set wrote = decompress[body, dst[op_at until dst.len as i64]]?;
            } else {
                if[wrote > CHUNK] {
                    return Err[error::CompError.CorruptData];
                };
                if[wrote > (dst.len as i64) - op_at] {
                    return Err[error::CompError.OutputTooSmall];
                };
                copy_bytes[dst, op_at, body, 0, wrote];
            };
            if[load32[src, at] != masked_crc[dst[op_at until op_at + wrote]]] {
                return Err[error::CompError.BadChecksum];
            };
            set op_at += wrote;
        } elif[kind < 0x80] {
            // 0x02 to 0x7f must be understood; 0x80 to 0xfd may be skipped
            return Err[error::CompError.UnsupportedVersion];
        };
        set at += len;
    };
    if[n == 0] {
        return Err[error::CompError.Truncated];
    };
    return Ok[op_at];
}
