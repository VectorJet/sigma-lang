/*
 * std/comp/zstd/decode — the Zstandard decoder (RFC 8878).
 *
 * The destination is the history window, so nothing is allocated. Literals
 * that have to be unpacked before they can be placed go to the far end of the
 * destination: what is written from the front never catches up with them
 * while the block still fits.
 */

mode[functional];

use[std::comp::checksum];
use[std::comp::error];
use[std::comp::zstd];
use[UNALIGNED, copy_bytes, copy_match, copy_near, if_less, load16, load32 from std::comp::wire];
use[raw_at from std::core::memory];

const MAGIC: u32           = 0xfd2fb528;
const SKIPPABLE_MAGIC: u32 = 0x184d2a50; // to ...5f
const BLOCK_MAX: i64       = 131072;

const BLOCK_RAW: i64        = 0;
const BLOCK_RLE: i64        = 1;
const BLOCK_COMPRESSED: i64 = 2;

const LITERALS_RAW: i64      = 0;
const LITERALS_RLE: i64      = 1;
const LITERALS_TREELESS: i64 = 3;

const TABLE_DEFAULT: i64    = 0;
const TABLE_RLE: i64        = 1;
const TABLE_COMPRESSED: i64 = 2;

// what the first bytes of a frame say
store Frame {
    mut header_len:   i64;
    mut content_size: i64; // -1: not given
    mut window:       i64;
    mut dictionary:   i64; // its ID, 0 for none
    mut checksum:     bool;
}

// Read the header of the frame src starts with.
func frame_header[src: slice[u8]] return[Frame!error::CompError] {
    expr n = src.len as i64;
    if[n < 5] { return Err[error::CompError.Truncated]; };
    if[load32[src, 0] != MAGIC] { return Err[error::CompError.CorruptData]; };
    expr flags = src[4] as i64;
    if[(flags & 8) != 0] { return Err[error::CompError.UnsupportedVersion]; };
    expr single  = (flags & 32) != 0;
    mut size_len = 1 << (flags >> 6);
    if[(flags >> 6) == 0 && !single] { set size_len = 0; };
    mut ids = flags & 3; // 0, 1, 2 or 4 bytes
    if[ids == 3] { set ids = 4; };
    mut at: i64     = 5;
    mut frame       = Frame[header_len = 0, content_size = 0 - 1, window = 0, dictionary = 0, checksum = (flags & 4) != 0];
    expr window_len = 1 - ((flags >> 5) & 1);
    if[at + window_len + ids + size_len > n] { return Err[error::CompError.Truncated]; };
    if[!single] {
        expr d           = src[at] as i64;
        expr whole       = 1 << (10 + (d >> 3));
        set frame.window = whole + whole / 8 * (d & 7);
        set at += 1;
    };
    over[k = 0 until ids] {
        set frame.dictionary = frame.dictionary | ((src[at + k] as i64) << (k * 8));
    };
    set at += ids;
    if[size_len > 0] {
        mut size: u64 = 0;
        over[k = 0 until size_len] {
            set size = size | ((src[at + k] as u64) << ((k * 8) as u64));
        };
        if[size >> 62 != 0] { return Err[error::CompError.WindowTooLarge]; };
        set frame.content_size = size as i64;
        if[size_len == 2] { set frame.content_size += 256; };
        set at += size_len;
    };
    if[single] { set frame.window = frame.content_size; };
    set frame.header_len = at;
    return Ok[frame];
}

// how far the sequences of a block have come
private store Sequences {
    mut left:    i64;
    mut op_at:   i64; // where in dst the next one goes
    mut bit_at:  i64; // the bits of s not read yet
    mut literal: i64; // the states
    mut offset:  i64;
    mut match_:  i64;
}

// the tables that outlive a block, and where its literals are
store Decoder {
    mut huffman:  HuffmanTable;
    mut literals: FseTable;
    mut offsets:  FseTable;
    mut matches:  FseTable;
    mut recent:   array[i64, 3];
    mut frame_at: i64; // where in dst the frame began
    mut lit_at:   i64;
    mut lit_len:  i64;
    mut unpacked: bool; // the literals are at the end of dst, not in src

    // The literals section of a block; returns its length.
    op read_literals[
        self: Decoder,
        src: slice[u8],
        dst: mut slice[u8],
        op_at: i64,
        block_max: i64,
    ] return[i64!error::CompError] {
        expr n = src.len as i64;
        if[n == 0] { return Err[error::CompError.Truncated]; };
        expr head = src[0] as i64;
        expr kind = head & 3;
        expr form = (head >> 2) & 3;
        if[kind == LITERALS_RAW || kind == LITERALS_RLE] {
            mut at: i64 = 1;
            mut len     = head >> 3;
            if[form == 1] {
                if[n < 2] { return Err[error::CompError.Truncated]; };
                set len = (load16[src, 0] as i64) >> 4;
                set at  = 2;
            } elif[form == 3] {
                if[n < 3] { return Err[error::CompError.Truncated]; };
                set len = ((load16[src, 0] as i64) | ((src[2] as i64) << 16)) >> 4;
                set at  = 3;
            };
            if[len > block_max] { return Err[error::CompError.CorruptData]; };
            set self.lit_len = len;
            if[kind == LITERALS_RAW] {
                if[len > n - at] { return Err[error::CompError.Truncated]; };
                set self.lit_at   = at;
                set self.unpacked = false;
                return Ok[at + len];
            };
            if[at >= n] { return Err[error::CompError.Truncated]; };
            if[len > (dst.len as i64) - op_at] { return Err[error::CompError.OutputTooSmall]; };
            set self.lit_at   = (dst.len as i64) - len;
            set self.unpacked = true;
            over[k = self.lit_at until dst.len as i64] { set dst[k] = src[at]; };
            return Ok[at + 1];
        };

        mut at: i64   = 3;
        mut bits: i64 = 10;
        if[form == 2] {
            set at   = 4;
            set bits = 14;
        } elif[form == 3] {
            set at   = 5;
            set bits = 18;
        };
        if[at > n] { return Err[error::CompError.Truncated]; };
        mut word: i64 = 0;
        over[k = 0 until at] { set word = word | ((src[k] as i64) << (k * 8)); };
        expr len    = (word >> 4) & ((1 << bits) - 1);
        expr packed = (word >> (4 + bits)) & ((1 << bits) - 1);
        if[len > block_max || len == 0] { return Err[error::CompError.CorruptData]; };
        if[packed > n - at] { return Err[error::CompError.Truncated]; };
        if[len > (dst.len as i64) - op_at] { return Err[error::CompError.OutputTooSmall]; };
        expr end = at + packed;
        if[kind != LITERALS_TREELESS] {
            set at += self.huffman.read[src[at until end]]?;
        } elif[!self.huffman.ready] {
            return Err[error::CompError.CorruptData];
        };
        set self.lit_len  = len;
        set self.lit_at   = (dst.len as i64) - len;
        set self.unpacked = true;
        self.huffman.decode[src[at until end], form != 0, dst, self.lit_at, len]?;
        return Ok[end];
    }

    // n literals from the front of what is left to dst[at..]
    private op place_literals[self: Decoder, src: slice[u8], dst: mut slice[u8], at: i64, n: i64] {
        if[self.unpacked] {
            copy_near[dst, at, dst, self.lit_at, n, self.lit_at + n];
        } else {
            copy_near[dst, at, src, self.lit_at, n, dst.len as i64];
        };
        set self.lit_at += n;
        set self.lit_len -= n;
    }

    // One compressed block; returns where the output is after it.
    op block[
        self: Decoder,
        src: slice[u8],
        dst: mut slice[u8],
        start: i64,
        block_max: i64,
    ] return[i64!error::CompError] {
        expr n    = src.len as i64;
        mut at    = self.read_literals[src, dst, start, block_max]?;
        mut op_at = start;
        if[at >= n] { return Err[error::CompError.Truncated]; };
        mut count = src[at] as i64;
        set at += 1;
        if[count >= 128] {
            if[count == 255] {
                if[n - at < 2] { return Err[error::CompError.Truncated]; };
                set count = (load16[src, at] as i64) + 0x7f00;
                set at += 2;
            } else {
                if[at >= n] { return Err[error::CompError.Truncated]; };
                set count = ((count - 128) << 8) | (src[at] as i64);
                set at += 1;
            };
        };
        if[count > 0] {
            if[at >= n] { return Err[error::CompError.Truncated]; };
            expr modes = src[at] as i64;
            set at += 1;
            if[(modes & 3) != 0] { return Err[error::CompError.CorruptData]; };
            set at += read_table[
                self.literals,
                modes >> 6,
                src[at until n],
                LITERAL_BASE[..],
                LITERAL_BITS[..],
                LITERAL_DEFAULT[..],
                LITERAL_DEFAULT_LOG,
                LITERAL_LOG,
            ]?;
            // an offset code is its own number of extra bits
            mut offset_base: array[u32, 32];
            mut offset_bits: array[u8, 32];
            over[c = 0 until 32] {
                set offset_base[c] = (1 << c) as u32;
                set offset_bits[c] = c as u8;
            };
            set at += read_table[
                self.offsets,
                (modes >> 4) & 3,
                src[at until n],
                offset_base[..],
                offset_bits[..],
                OFFSET_DEFAULT[..],
                OFFSET_DEFAULT_LOG,
                OFFSET_LOG,
            ]?;
            set at += read_table[
                self.matches,
                (modes >> 2) & 3,
                src[at until n],
                MATCH_BASE[..],
                MATCH_BITS[..],
                MATCH_DEFAULT[..],
                MATCH_DEFAULT_LOG,
                MATCH_LOG,
            ]?;
            set op_at = self.sequences[src, src[at until n], count, dst, start, start + block_max]?;
        } elif[at != n] {
            return Err[error::CompError.CorruptData];
        };
        // what no sequence claimed ends the block
        expr left = self.lit_len;
        if[left > (dst.len as i64) - op_at] { return Err[error::CompError.OutputTooSmall]; };
        if[op_at + left > start + block_max] { return Err[error::CompError.CorruptData]; };
        self.place_literals[src, dst, op_at, left];
        return Ok[op_at + left];
    }

    private op sequences[
        self: Decoder,
        src: slice[u8],
        s: slice[u8],
        count: i64,
        dst: mut slice[u8],
        start: i64,
        block_end: i64,
    ] return[i64!error::CompError] {
        mut bit_at = stream_end[s];
        expr need  = self.literals.log + self.offsets.log + self.matches.log;
        if[bit_at < need] { return Err[error::CompError.CorruptData]; };
        mut w         = bits_below[s, bit_at];
        mut q         = Sequences[left = count, op_at = start, bit_at = bit_at - need];
        set q.literal = top[w, self.literals.log];
        set w         = w << (self.literals.log as u64);
        set q.offset  = top[w, self.offsets.log];
        set w         = w << (self.offsets.log as u64);
        set q.match_  = top[w, self.matches.log];
        limit[q.left > 0] {
            if[UNALIGNED && !self.run[q, src, s, dst, block_end]] {
                return Err[error::CompError.CorruptData];
            };
            self.step[q, src, s, dst, block_end]?;
        };
        if[q.bit_at != 0] { return Err[error::CompError.CorruptData]; };
        return Ok[q.op_at];
    }

    /*
     * Do sequences for as long as nothing they touch is near an edge; the one
     * it stops before is for step. False: a distance goes too far back.
     *
     * Nothing is called in here and everything is an address, so that all of
     * it stays in registers. What the raw loads and stores rest on:
     *   - the next bits are in the word at word_at, whose highest `used` (7
     *     at most) are taken. It has eight bytes or more before it in s, and
     *     the values of a sequence take 63 bits at most, so the loads after
     *     them are in s too;
     *   - a state is inside its table: the first ones are `log` bits, and no
     *     state of a table that is ready leads out of it, see FseTable;
     *   - lit_to <= lit_limit: 16 bytes from the end of the literals taken
     *     can be read, and copying them reads less than that too much;
     *   - end <= out_limit, and end + 40 <= lit_to where literals wait in
     *     dst: 40 bytes from the end of the match can be scribbled on. The
     *     literals write up to 16 after themselves; a match, 31, or 40 from
     *     where it began if its distance is under 8;
     *   - the source of a match is not before the frame.
     */
    private op run[
        self: Decoder,
        q: Sequences,
        src: slice[u8],
        s: slice[u8],
        dst: mut slice[u8],
        block_end: i64,
    ] return[bool] {
        if[!self.literals.ready || !self.offsets.ready || !self.matches.ready] { return true; };
        if[q.left < 2 || q.bit_at < 120 || q.bit_at > (s.len as i64) * 8 || dst.len < 48 || src.len < 32] { return true; };
        @unsafe {
            expr dst_at    = bitcast[addr[dst[0]], i64];
            mut lit_base   = bitcast[addr[src[0]], i64];
            mut lit_limit  = (src.len as i64) - 16;
            mut slack: i64 = 1 << 60; // with literals not in dst, no such limit
            if[self.unpacked] {
                set lit_base  = dst_at;
                set lit_limit = (dst.len as i64) - 16;
                set slack     = 0 - 40;
            };
            set lit_limit  = lit_base +% if_less[lit_limit, self.lit_at + self.lit_len];
            expr out_limit = dst_at +% if_less[block_end, (dst.len as i64) - 40];
            expr frame     = dst_at +% self.frame_at;
            expr bits_at   = bitcast[addr[s[0]], i64] -% 8;
            expr low_at    = bits_at +% 16;
            expr lit_cells = bitcast[addr[self.literals.cell[0]], i64];
            expr off_cells = bitcast[addr[self.offsets.cell[0]], i64];
            expr mat_cells = bitcast[addr[self.matches.cell[0]], i64];
            mut lit_state  = q.literal;
            mut off_state  = q.offset;
            mut mat_state  = q.match_;
            mut word_at    = bits_at +% ((q.bit_at +% 7) >> 3);
            mut used       = ((0 -% q.bit_at) & 7) as u64;
            mut left       = q.left;
            mut out        = dst_at +% q.op_at;
            mut lit        = lit_base +% self.lit_at;
            expr r_at      = bitcast[addr[self.recent[0]], i64]; // three i64
            mut good       = true;
            limit[left > 1 && word_at >= low_at] {
                expr lc = deref[raw_at[lit_cells +% (lit_state << 3)], u64];
                expr oc = deref[raw_at[off_cells +% (off_state << 3)], u64];
                expr mc = deref[raw_at[mat_cells +% (mat_state << 3)], u64];
                // the fields side by side, none so large that it reaches the next
                expr sums     = oc +% mc +% lc;
                expr off_bits = (oc >> 32) & 255;
                expr all_bits = (sums >> 32) & 255;
                mut w         = deref[raw_at[word_at], u64] << used;
                expr value    = ((oc & 0xffffffff) +% ((w >> 1) >> (63 ^^ off_bits))) as[truncate, i64];
                expr done     = used +% all_bits;
                mut states    = w << (all_bits & 63);
                set w         = w << off_bits;
                // up to 26 bits of states come after the lengths
                if[all_bits > 31] {
                    expr below = used +% off_bits;
                    set w      = deref[raw_at[word_at -% ((below >> 3) as i64)], u64] << (below & 7);
                    set states = deref[raw_at[word_at -% ((done >> 3) as i64)], u64] << (done & 7);
                };
                mut match_n = (mc & 0xffffffff) as i64;
                mut lit_n   = (lc & 0xffffffff) as i64;
                // most have none
                if[all_bits != off_bits] {
                    expr mat_bits = (mc >> 32) & 255;
                    expr lit_bits = (lc >> 32) & 255;
                    set match_n   = match_n +% (((w >> 1) >> (63 ^^ mat_bits)) as[truncate, i64]);
                    set w         = w << mat_bits;
                    set lit_n     = lit_n +% (((w >> 1) >> (63 ^^ lit_bits)) as[truncate, i64]);
                };

                expr lit_to  = lit +% lit_n;
                expr mat_out = out +% lit_n;
                expr end     = mat_out +% match_n;
                // each is below zero if it does not fit
                if[((lit_limit -% lit_to) | (out_limit -% end) | (lit_to +% slack -% end)) < 0] { break; };

                mut distance = value -% 3;
                expr latest  = deref[raw_at[r_at], i64];
                if[value > 3] {
                    set deref[raw_at[r_at +% 16], i64] = deref[raw_at[r_at +% 8], i64];
                    set deref[raw_at[r_at +% 8], i64]  = latest;
                    set deref[raw_at[r_at], i64]       = distance;
                } else {
                    // one of the recent distances; see step
                    mut which = value;
                    if[lit_n != 0] { set which = value -% 1; };
                    set distance = latest;
                    if[which != 0] {
                        expr second = deref[raw_at[r_at +% 8], i64];
                        if[which == 1] {
                            set distance = second;
                        } else {
                            if[which == 2] { set distance = deref[
                                raw_at[r_at +% 16],
                                i64,
                            ]; } else { set distance = latest -% 1; };
                            set deref[raw_at[r_at +% 16], i64] = second;
                        };
                        set deref[raw_at[r_at +% 8], i64] = latest;
                        set deref[raw_at[r_at], i64]      = distance;
                    };
                };
                if[((distance -% 1) as[truncate, u64]) >= ((mat_out -% frame) as[truncate, u64])] {
                    set good = false;
                    break;
                };

                // the states, for which the bits are there: see above
                expr ln       = (lc >> 40) & 255;
                expr mn       = (mc >> 40) & 255;
                expr on       = (oc >> 40) & 255;
                set lit_state = ((lc >> 48) +% ((states >> 1) >> (63 ^^ ln))) as[truncate, i64];
                set states    = states << ln;
                set mat_state = ((mc >> 48) +% ((states >> 1) >> (63 ^^ mn))) as[truncate, i64];
                set states    = states << mn;
                set off_state = ((oc >> 48) +% ((states >> 1) >> (63 ^^ on))) as[truncate, i64];
                expr past     = done +% ((sums >> 40) & 255);
                set word_at   = word_at -% ((past >> 3) as i64);
                set used      = past & 7;
                set left      = left -% 1;

                set deref[raw_at[out], u64]      = deref[raw_at[lit], u64];
                set deref[raw_at[out +% 8], u64] = deref[raw_at[lit +% 8], u64];
                if[lit_n > 16] {
                    mut k: i64 = 16;
                    limit[k < lit_n] {
                        set deref[raw_at[out +% k], u64]      = deref[raw_at[lit +% k], u64];
                        set deref[raw_at[out +% k +% 8], u64] = deref[raw_at[lit +% k +% 8], u64];
                        set k                                 = k +% 16;
                    };
                };
                set lit = lit_to;
                set out = end;

                mut at    = mat_out;
                mut from_ = mat_out -% distance;
                if[distance < 8] {
                    // eight bytes one by one; from there on a multiple of the
                    // distance that is 8 or more reaches no further back
                    limit[at < mat_out +% 8] {
                        set deref[raw_at[at], u8] = deref[raw_at[from_], u8];
                        set at                    = at +% 1;
                        set from_                 = from_ +% 1;
                    };
                    set from_ = at -% ((0x0e0c0a0809080800 >> (distance << 3)) & 255);
                };
                // 32 bytes a turn, the first of them without asking
                limit {
                    set deref[raw_at[at], u64]       = deref[raw_at[from_], u64];
                    set deref[raw_at[at +% 8], u64]  = deref[raw_at[from_ +% 8], u64];
                    set deref[raw_at[at +% 16], u64] = deref[raw_at[from_ +% 16], u64];
                    set deref[raw_at[at +% 24], u64] = deref[raw_at[from_ +% 24], u64];
                    set at                           = at +% 32;
                    set from_                        = from_ +% 32;
                    if[at >= end] { break; };
                };
            };
            set q.literal    = lit_state;
            set q.offset     = off_state;
            set q.match_     = mat_state;
            set q.bit_at     = ((word_at -% bits_at) << 3) -% (used as[truncate, i64]);
            set q.left       = left;
            set q.op_at      = out -% dst_at;
            expr taken       = lit -% lit_base -% self.lit_at;
            set self.lit_at  = self.lit_at + taken;
            set self.lit_len = self.lit_len - taken;
            return good;
        };
    }

    // One sequence, wherever it is.
    private op step[
        self: Decoder,
        q: Sequences,
        src: slice[u8],
        s: slice[u8],
        dst: mut slice[u8],
        block_end: i64,
    ] return[bool!error::CompError] {
        // Nothing below can overflow: values come from at most 32 bits and
        // positions stay inside dst and src, so the arithmetic is plain.
        expr lc       = self.literals.cell[q.literal & 511];
        expr oc       = self.offsets.cell[q.offset & 511];
        expr mc       = self.matches.cell[q.match_ & 511];
        expr lit_bits = ((lc >> 32) & 255) as i64;
        expr off_bits = ((oc >> 32) & 255) as i64;
        expr mat_bits = ((mc >> 32) & 255) as i64;
        mut w         = bits_below[s, q.bit_at];
        expr value    = ((oc & 0xffffffff) as[truncate, i64]) +% top[w, off_bits];
        set q.bit_at  = q.bit_at -% off_bits;
        set w         = bits_below[s, q.bit_at];
        expr match_n  = ((mc & 0xffffffff) as[truncate, i64]) +% top[w, mat_bits];
        set w         = w << (mat_bits as u64);
        expr lit_n    = ((lc & 0xffffffff) as[truncate, i64]) +% top[w, lit_bits];
        set q.bit_at  = q.bit_at -% mat_bits -% lit_bits;

        mut distance = value -% 3;
        if[value > 3] {
            set self.recent[2] = self.recent[1];
            set self.recent[1] = self.recent[0];
        } else {
            // one of the recent distances; after no literals, the first of
            // them would only prolong the match before
            mut which = value -% 1;
            if[lit_n == 0] { set which = value; };
            if[which == 3] { set distance = self.recent[0] -% 1; } else { set distance = self.recent[which]; };
            if[which > 1] { set self.recent[2] = self.recent[1]; };
            if[which > 0] { set self.recent[1] = self.recent[0]; };
        };
        set self.recent[0] = distance;

        expr lit_end = q.op_at +% lit_n;
        expr end     = lit_end +% match_n;
        if[lit_n > self.lit_len || distance <= 0 || distance > lit_end -% self.frame_at || end > block_end] {
            return Err[error::CompError.CorruptData];
        };
        mut room = dst.len as i64;
        if[self.unpacked] { set room = self.lit_at + lit_n; };
        if[end > room] { return Err[error::CompError.OutputTooSmall]; };
        self.place_literals[src, dst, q.op_at, lit_n];
        copy_match[dst, lit_end, distance, match_n, room];
        set q.op_at = end;

        set q.left -= 1;
        if[q.left > 0] {
            expr ln       = ((lc >> 40) & 255) as i64;
            expr mn       = ((mc >> 40) & 255) as i64;
            expr on       = ((oc >> 40) & 255) as i64;
            set w         = bits_below[s, q.bit_at];
            set q.literal = ((lc >> 48) as i64) +% top[w, ln];
            set w         = w << (ln as u64);
            set q.match_  = ((mc >> 48) as i64) +% top[w, mn];
            set w         = w << (mn as u64);
            set q.offset  = ((oc >> 48) as i64) +% top[w, on];
            set q.bit_at  = q.bit_at -% ln -% mn -% on;
        };
        if[q.bit_at < 0] { return Err[error::CompError.CorruptData]; };
        return Ok[true];
    }

    // forget the frame before
    op begin_frame[self: Decoder, at: i64] {
        set self.huffman.ready  = false;
        set self.literals.ready = false;
        set self.offsets.ready  = false;
        set self.matches.ready  = false;
        set self.recent[0]      = 1;
        set self.recent[1]      = 4;
        set self.recent[2]      = 8;
        set self.frame_at       = at;
    }
}

// One of the three tables of a block, by its mode; returns the bytes it took.
private func read_table[
    table: FseTable,
    how: i64,
    src: slice[u8],
    values: slice[u32],
    extra: slice[u8],
    default_counts: slice[i16],
    default_log: i64,
    max_log: i64,
] return[i64!error::CompError] {
    if[how == TABLE_DEFAULT] {
        table.build[default_counts, default_log, values, extra];
        return Ok[0];
    };
    if[how == TABLE_RLE] {
        if[src.len == 0] { return Err[error::CompError.Truncated]; };
        expr s = src[0] as i64;
        if[s >= (values.len as i64)] { return Err[error::CompError.CorruptData]; };
        table.set_single[values[s] as u64, extra[s] as u64];
        return Ok[1];
    };
    if[how == TABLE_COMPRESSED] {
        mut counts = fse_counts_new[];
        counts.read[src, values.len as i64, max_log]?;
        if[!table.build[counts.count[0 until counts.len], counts.log, values, extra]] {
            return Err[error::CompError.CorruptData];
        };
        return Ok[counts.used];
    };
    if[!table.ready] { return Err[error::CompError.CorruptData]; };
    return Ok[0];
}

// Decode every frame in src into dst, which has to hold all of the output;
// skippable frames are skipped. Returns the number of bytes written. The rest
// of dst may have been used as scratch.
func decompress[src: slice[u8], dst: mut slice[u8]] return[i64!error::CompError] {
    expr n         = src.len as i64;
    mut at: i64    = 0;
    mut op_at: i64 = 0;
    if[n == 0] { return Err[error::CompError.Truncated]; };
    mut d = Decoder[
        huffman = huffman_table_new[],
        literals = fse_table_new[],
        offsets = fse_table_new[],
        matches = fse_table_new[],
        frame_at = 0,
        lit_at = 0,
        lit_len = 0,
        unpacked = false,
    ];
    limit[at < n] {
        if[n - at < 4] { return Err[error::CompError.Truncated]; };
        if[(load32[src, at] & 0xfffffff0) == SKIPPABLE_MAGIC] {
            if[n - at < 8] { return Err[error::CompError.Truncated]; };
            expr len = load32[src, at + 4] as i64;
            if[len > n - at - 8] { return Err[error::CompError.Truncated]; };
            set at += 8 + len;
            continue;
        };
        expr frame = frame_header[src[at until n]]?;
        if[frame.dictionary != 0] { return Err[error::CompError.InvalidDictionary]; };
        if[frame.content_size > (dst.len as i64) - op_at] { return Err[error::CompError.OutputTooSmall]; };
        set at += frame.header_len;
        mut block_max = BLOCK_MAX;
        if[frame.window < block_max] { set block_max = frame.window; };
        d.begin_frame[op_at];
        expr start = op_at;
        mut sum    = checksum::xxh64_new[0];
        mut last   = false;
        limit[!last] {
            if[n - at < 3] { return Err[error::CompError.Truncated]; };
            expr head = (load16[src, at] as i64) | ((src[at + 2] as i64) << 16);
            set at += 3;
            set last  = (head & 1) != 0;
            expr kind = (head >> 1) & 3;
            expr len  = head >> 3;
            if[len > block_max] { return Err[error::CompError.CorruptData]; };
            mut takes = len;
            if[kind == BLOCK_RLE] { set takes = 1; };
            if[takes > n - at] { return Err[error::CompError.Truncated]; };
            if[kind == BLOCK_COMPRESSED] {
                set op_at = d.block[src[at until at + len], dst, op_at, block_max]?;
            } elif[kind == BLOCK_RAW || kind == BLOCK_RLE] {
                if[len > (dst.len as i64) - op_at] { return Err[error::CompError.OutputTooSmall]; };
                if[kind == BLOCK_RAW] {
                    copy_bytes[dst, op_at, src, at, len];
                } else {
                    over[k = op_at until op_at + len] { set dst[k] = src[at]; };
                };
                set op_at += len;
            } else {
                return Err[error::CompError.CorruptData];
            };
            set at += takes;
            // while it is still in the cache
            if[frame.checksum] { sum.take[dst[start until op_at]]; };
        };
        if[frame.content_size >= 0 && op_at - start != frame.content_size] {
            return Err[error::CompError.CorruptData];
        };
        if[frame.checksum] {
            if[n - at < 4] { return Err[error::CompError.Truncated]; };
            if[load32[src, at] != ((sum.finish[dst[start until op_at]] & 0xffffffff) as u32)] {
                return Err[error::CompError.BadChecksum];
            };
            set at += 4;
        };
    };
    return Ok[op_at];
}
