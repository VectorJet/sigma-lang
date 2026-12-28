/*
 * std/comp/zstd/encode — the Zstandard encoder.
 *
 * Every block of up to 128 KiB is parsed into sequences, and its literals and
 * its sequences each get the cheapest of the codings the format offers them.
 * A block that does not shrink is stored.
 */

mode[functional];

use[std::comp::bitsink];
use[std::comp::checksum];
use[std::comp::error];
use[std::comp::matcher];
use[std::comp::zstd];
use[copy_bytes, copy_near, if_less, peek64, poke64, store16, store32, store64 from std::comp::wire];
use[std::core::integers];
use[raw_at from std::core::memory];

// a block's literals, side by side, take this much of the work
const LITERAL_WORK: i64   = 32768;
const MAX_WINDOW_LOG: i64 = 23; // what every decoder has to accept

const MIN_WORK: i64 = 49152;

// from here on the matcher looks two bytes ahead, not one
private const TWICE_LEVEL: i64 = 8;

// from here on blocks end where the kind of data changes
private const SPLIT_LEVEL: i64 = 2;

private const STRETCH: i64       = 8192;
private const STEP: i64          = 37;
private const SAMPLES: i64       = 222; // of a stretch
private const APART: i64         = 17;
private const BLOCK_MAX_LOG: i64 = 17;

// The work that lets compress look back over all of n bytes (at most 8 MiB).
// Anything from MIN_WORK up will do; less of it means a shorter window.
func work_len[n: i64] return[i64] {
    return LITERAL_WORK + matcher::matcher_work[n, MAX_WINDOW_LOG];
}

// the most that n bytes can take
func max_compressed_len[n: i64] return[i64] {
    return 18 + n + 3 * (n / BLOCK_MAX + 1);
}

/*
 * Encode src as one frame with its size and a checksum. work holds MIN_WORK
 * entries or more (work_len says what is worth giving), level is 1 (fast) to
 * 9 (small). dst never needs more than max_compressed_len[src.len] bytes.
 */
func compress[src: slice[u8], dst: mut slice[u8], work: mut slice[u32], level: i64] return[i64!error::CompError] {
    expr n = src.len as i64;
    if[(work.len as i64) < MIN_WORK] { return Err[error::CompError.ScratchTooSmall]; };
    if[(dst.len as i64) < 18] { return Err[error::CompError.OutputTooSmall]; };
    mut tables = work[LITERAL_WORK until work.len as i64];
    matcher::check_input[src, tables]?;
    expr by = matcher::clamp_level[level];
    mut m   = matcher::matcher_new[src, tables, SEARCH[by], MAX_WINDOW_LOG, 0, BLOCK_MAX, ROWS[by]];

    store32[dst, 0, MAGIC];
    mut at: i64   = 5;
    mut size_form = 3;
    if[n < 256] { set size_form = 0; } elif[n < 65792] { set size_form = 1; } elif[n < 4294967296] { set size_form = 2; };
    // a block may not be larger than the window, so that is never declared
    // smaller than the largest block
    mut log = m.window_log;
    if[log < BLOCK_MAX_LOG] { set log = BLOCK_MAX_LOG; };
    expr single = n <= 1 << log;
    if[single] {
        set dst[4] = ((size_form << 6) | 32 | 4) as u8;
    } else {
        set dst[4] = ((size_form << 6) | 4) as u8;
        set dst[5] = ((log - 10) << 3) as u8;
        set at     = 6;
    };
    if[size_form == 0] {
        set dst[at] = n as u8;
        set at += 1;
    } elif[size_form == 1] {
        store16[dst, at, (n - 256) as u32];
        set at += 2;
    } elif[size_form == 2] {
        store32[dst, at, n as u32];
        set at += 4;
    } else {
        store64[dst, at, n as u64];
        set at += 8;
    };

    mut enc           = Encoder[literals = view_bytes[work[0 until LITERAL_WORK]], lit_len = 0];
    set enc.recent[0] = 1;
    set enc.recent[1] = 4;
    set enc.recent[2] = 8;
    over[k = 0 until 3] { set m.recent[k] = enc.recent[k]; };
    set m.valued = true;
    // From level 6 on it looks for a better match at the next byte, but not
    // after a long one; level 6 only at a few, which takes a tenth less time.
    if[by == 6] {
        set m.content = 16;
        set m.depth   = 10;
        set m.second  = 4;
    } elif[by == 7] {
        set m.content = 64;
        set m.depth   = 14;
        set m.second  = 14;
    } elif[by >= TWICE_LEVEL] {
        set m.content = 273;
        set m.depth   = 15;
        set m.second  = 15;
        set m.twice   = true;
    };
    mut sum        = checksum::xxh64_new[0];
    mut start: i64 = 0;
    mut last       = false;
    limit[!last] {
        if[at + 3 > (dst.len as i64)] { return Err[error::CompError.OutputTooSmall]; };
        mut end = start + if_less[BLOCK_MAX, n - start];
        if[by >= SPLIT_LEVEL] {
            set end = start + block_len[src, start];
        } elif[end - start == BLOCK_MAX] {
            set end = start + quick_len[src[start until end]];
        };
        expr count = m.parse[start, end];
        if[(count + 1) * 3 > (m.triples.len as i64)] { set end = m.next; };
        set last = end == n;
        sum.take[src[0 until end]]; // while it is still in the cache

        mut kind  = BLOCK_RAW;
        mut body  = end - start;
        expr room = if_less[body - 1, (dst.len as i64) - at - 3];
        if[body > 2 && all_same[src, start, end]] {
            if[at + 4 > (dst.len as i64)] { return Err[error::CompError.OutputTooSmall]; };
            set kind        = BLOCK_RLE;
            set dst[at + 3] = src[start];
        } elif[body > 0 && room > 0] {
            expr len = enc.block[src, start, end, m.triples, count, dst[at + 3 until at + 3 + room]];
            if[len > 0] {
                set kind = BLOCK_COMPRESSED;
                set body = len;
                over[k = 0 until 3] { set enc.recent[k] = m.recent[k]; };
            };
        };
        // of a block that is not compressed the decoder learns no distances
        if[kind != BLOCK_COMPRESSED] { over[k = 0 until 3] { set m.recent[k] = enc.recent[k]; }; };
        expr head = ((last as i64) | (kind << 1) | (body << 3)) as u32;
        store16[dst, at, head & 65535];
        set dst[at + 2] = (head >> 16) as u8;
        set at += 3;
        if[kind == BLOCK_RAW] {
            if[body > (dst.len as i64) - at] { return Err[error::CompError.OutputTooSmall]; };
            copy_bytes[dst, at, src, start, body];
        };
        if[kind == BLOCK_RLE] { set at += 1; } else { set at += body; };
        set start = end;
    };
    if[at + 4 > (dst.len as i64)] { return Err[error::CompError.OutputTooSmall]; };
    store32[dst, at, (sum.finish[src] & 0xffffffff) as u32];
    return Ok[at + 4];
}

/*
 * How much of src from `start` on to make a block of. It ends where the bytes
 * begin to be of another kind than those in it so far: the codes made for
 * them all would fit neither. Samples tell, every STEPth pair of bytes, and
 * they are compared stretch by stretch.
 */
private func block_len[src: slice[u8], start: i64] return[i64] {
    expr n    = src.len as i64;
    expr most = if_less[BLOCK_MAX, n - start];
    if[most < 2 * STRETCH] { return most; };
    if[start < 0 || start >= n] { halt; };
    mut past: array[u32, 256];
    mut now: array[u32, 256];
    mut len: i64      = 0;
    mut seen: i64     = 0;
    mut patience: i64 = 3;
    @unsafe {
        expr src_at  = bitcast[addr[src[0]], i64] +% start;
        expr past_at = bitcast[addr[past[0]], i64];
        expr now_at  = bitcast[addr[now[0]], i64];
        limit[len +% STRETCH <= most] {
            mut at    = src_at +% len;
            expr last = at +% STRETCH -% 1;
            limit[at < last] {
                expr both            = (deref[raw_at[at], u8] as i64) *% 5 +% (deref[raw_at[at +% 1], u8] as i64);
                expr slot            = raw_at[now_at +% ((both & 255) << 2)];
                set deref[slot, u32] = deref[slot, u32] +% 1;
                set at               = at +% STEP;
            };
            // how far apart they are, both taken to as many samples
            expr of_past   = seen;
            mut apart: i64 = 0;
            over[k = 0 until 256] {
                expr a                                      = deref[raw_at[past_at +% (k << 2)], u32] as i64;
                expr b                                      = deref[raw_at[now_at +% (k << 2)], u32] as i64;
                expr d                                      = a *% SAMPLES -% b *% of_past;
                set apart                                   = apart +% ((d ^^ (d >> 63)) -% (d >> 63));
                set deref[raw_at[past_at +% (k << 2)], u32] = (a +% b) as u32;
                set deref[raw_at[now_at +% (k << 2)], u32]  = 0;
            };
            if[len > 0 && apart *% 16 > of_past *% SAMPLES *% (APART +% patience)] { return len; };
            if[patience > 0] { set patience = patience -% 1; };
            set seen = seen +% SAMPLES;
            set len  = len +% STRETCH;
        };
    };
    return most;
}

// bytes of a sample for quick_len
private const SAMPLE: i64 = 512;

/*
 * block_len for the fastest level, of a whole block: whether its two ends are
 * alike is all it looks at, and if not, which of them the middle is like.
 */
private func quick_len[src: slice[u8]] return[i64] {
    expr n = src.len as i64;
    mut first: array[u32, 256];
    mut last: array[u32, 256];
    count_bytes[src[0 until SAMPLE], first[..]];
    count_bytes[src[n - SAMPLE until n], last[..]];
    if[apart_by[first[..], last[..]] * 8 < SAMPLE * 7] { return n; };
    mut middle: array[u32, 256];
    count_bytes[src[(n - SAMPLE) / 2 until (n + SAMPLE) / 2], middle[..]];
    expr more = apart_by[first[..], middle[..]] - apart_by[last[..], middle[..]];
    if[more > SAMPLE / 3] { return n / 4; };
    if[more < 0 - SAMPLE / 3] { return n / 4 * 3; };
    return n / 2;
}

private func apart_by[a: slice[u32], b: slice[u32]] return[i64] {
    if[a.len < 256 || b.len < 256] { halt; };
    mut sum: i64 = 0;
    @unsafe {
        expr a_at = bitcast[addr[a[0]], i64];
        expr b_at = bitcast[addr[b[0]], i64];
        over[k = 0 until 256] {
            expr d  = (deref[raw_at[a_at +% (k << 2)], u32] as i64) -% (deref[raw_at[b_at +% (k << 2)], u32] as i64);
            set sum = sum +% ((d ^^ (d >> 63)) -% (d >> 63));
        };
    };
    return sum;
}

// scratch words as four times as many bytes
private func view_bytes[w: mut slice[u32]] return[mut slice[u8]] {
    @unsafe {
        return view[bitcast[addr[w[0]], ptr[u8]], (w.len as i64) * 4] as mut slice[u8];
    };
}

private func all_same[s: slice[u8], start: i64, end: i64] return[bool] {
    expr first = s[start];
    over[k = start + 1 until end] {
        if[s[k] != first] { return false; };
    };
    return true;
}

/*
 * The first pass over a block's triples: put the literals side by side,
 * leave their number in lit_len, count the codes, and rewrite t as told
 * at `block`. Returns where in src the last match ends.
 *
 * The matcher's triples add up to no more than the block, which is what
 * `left` makes sure of before anything is copied; literals has room for
 * a block. Copies of sixteen bytes are made only where both sides have
 * them. A literal code is below 36, a match code below 53, and an offset
 * value below 2^32, as it was in 32 bits (and wrapping is ruled out by
 * its being a distance inside src).
 */
private func gather[
    enc: Encoder,
    src: slice[u8],
    start: i64,
    end: i64,
    t: mut slice[u32],
    lit_freqs: mut slice[u32],
    mat_freqs: mut slice[u32],
    off_freqs: mut slice[u32],
] return[i64] {
    set enc.lit_len = 0;
    if[t.len == 0] { return start; };
    expr _block = src[start until end];
    expr _codes = (lit_freqs[35] as i64) + (mat_freqs[52] as i64) + (off_freqs[31] as i64);
    expr _room  = enc.literals[end - start - 1];
    @unsafe {
        expr src_at    = bitcast[addr[src[0]], i64];
        expr src_edge  = src_at +% (src.len as i64) -% 16;
        expr lits_at   = bitcast[addr[enc.literals[0]], i64];
        expr lits_edge = lits_at +% (enc.literals.len as i64) -% 16;
        expr lit_count = bitcast[addr[lit_freqs[0]], i64];
        expr mat_count = bitcast[addr[mat_freqs[0]], i64];
        expr off_count = bitcast[addr[off_freqs[0]], i64];
        expr lit_words = bitcast[addr[LITERAL_WORD[0]], i64];
        expr mat_words = bitcast[addr[MATCH_WORD[0]], i64];
        mut at         = bitcast[addr[t[0]], i64];
        expr stop      = at +% ((t.len as i64) << 2);
        mut from_      = src_at +% start;
        mut to_at      = lits_at;
        mut left       = end -% start;
        limit[at < stop] {
            expr lit_n  = deref[raw_at[at], u32] as i64;
            expr mat_n  = deref[raw_at[at +% 4], u32] as i64;
            expr value  = deref[raw_at[at +% 8], u32] as i64;
            set left    = left -% lit_n -% mat_n;
            expr over_3 = mat_n -% 3;
            if[(left | over_3) < 0 || value == 0] { halt; };
            if[lit_n > 16 || from_ > src_edge || to_at > lits_edge] {
                copy_near[enc.literals, to_at -% lits_at, src, from_ -% src_at, lit_n, enc.literals.len as i64];
            } else {
                poke64[to_at, peek64[from_]];
                poke64[to_at +% 8, peek64[from_ +% 8]];
            };
            set to_at = to_at +% lit_n;
            set from_ = from_ +% lit_n +% mat_n;

            mut lw: i64 = 0;
            if[lit_n < 64] {
                set lw = deref[raw_at[lit_words +% (lit_n << 2)], u32] as i64;
            } else {
                expr high = 63 -% integers::clz[lit_n as[truncate, u64]];
                set lw    = (lit_n -% (1 << high)) | (high << 16) | ((high +% 19) << 24);
            };
            mut mw: i64 = 0;
            if[over_3 < 128] {
                set mw = deref[raw_at[mat_words +% (over_3 << 2)], u32] as i64;
            } else {
                expr high = 63 -% integers::clz[over_3 as[truncate, u64]];
                set mw    = (over_3 -% (1 << high)) | (high << 16) | ((high +% 36) << 24);
            };
            expr lc                         = lw >> 24;
            expr mc                         = mw >> 24;
            expr oc                         = 63 -% integers::clz[value as[truncate, u64]];
            set deref[raw_at[at], u32]      = (lw & 0xffffffff) as u32;
            set deref[raw_at[at +% 4], u32] = (mw & 0xffffffff) as u32;
            expr a                          = raw_at[lit_count +% (lc << 2)];
            expr b                          = raw_at[mat_count +% (mc << 2)];
            expr c                          = raw_at[off_count +% (oc << 2)];
            set deref[a, u32]               = deref[a, u32] +% 1;
            set deref[b, u32]               = deref[b, u32] +% 1;
            set deref[c, u32]               = deref[c, u32] +% 1;
            set at                          = at +% 12;
        };
        set enc.lit_len = to_at -% lits_at;
        return from_ -% src_at;
    };
}

store Encoder {
    mut literals: mut slice[u8];
    mut lit_len:  i64;
    mut recent:   array[i64, 3];

    /*
     * One compressed block into all of dst; returns its length, or 0 when it
     * does not fit. The triples are rewritten: literals and length, each with
     * its code from bit CODE_AT up, and offset value.
     */
    op block[
        self: Encoder,
        src: slice[u8],
        start: i64,
        end: i64,
        t: mut slice[u32],
        count: i64,
        dst: mut slice[u8],
    ] return[i64] {
        mut lit_freqs: array[u32, 36];
        mut mat_freqs: array[u32, 53];
        mut off_freqs: array[u32, 32];
        mut lits: i64 = 0;
        mut p         = start;
        set p = gather[
            self,
            src,
            start,
            end,
            t[0 until count * 3],
            lit_freqs[..],
            mat_freqs[..],
            off_freqs[..],
        ];
        set lits = self.lit_len;
        copy_bytes[self.literals, lits, src, p, end - p];
        set lits += end - p;
        set self.lit_len = lits;

        mut at = self.write_literals[dst];
        if[at < 0 || at + 5 > (dst.len as i64)] { return 0; };
        if[count < 128] {
            set dst[at] = count as u8;
            set at += 1;
        } elif[count < 0x7f00] {
            set dst[at]     = ((count >> 8) + 128) as u8;
            set dst[at + 1] = (count & 255) as u8;
            set at += 2;
        } else {
            set dst[at] = 255;
            store16[dst, at + 1, (count - 0x7f00) as u32];
            set at += 3;
        };
        if[count == 0] { return at; };
        expr modes = at;
        set at += 1;
        mut lit_enc    = fse_encoder_new[];
        mut off_enc    = fse_encoder_new[];
        mut mat_enc    = fse_encoder_new[];
        mut sink       = bitsink::bit_sink[dst, at];
        expr a         = pick_table[lit_enc, sink, lit_freqs[..], count, LITERAL_DEFAULT[..], LITERAL_DEFAULT_LOG, LITERAL_LOG];
        expr b         = pick_table[off_enc, sink, off_freqs[..], count, OFFSET_DEFAULT[..], OFFSET_DEFAULT_LOG, OFFSET_LOG];
        expr c         = pick_table[mat_enc, sink, mat_freqs[..], count, MATCH_DEFAULT[..], MATCH_DEFAULT_LOG, MATCH_LOG];
        set dst[modes] = ((a << 6) | (b << 4) | (c << 2)) as u8;

        // last to first, since the decoder reads backwards
        mut lit_state: i64 = 0;
        mut off_state: i64 = 0;
        mut mat_state: i64 = 0;
        mut k              = count - 1;
        limit[k >= 0] {
            if[k < count - 1] {
                // as many as go without a look at the room
                mut states: array[i64, 3];
                set states[0] = lit_state;
                set states[1] = off_state;
                set states[2] = mat_state;
                set k         = write_inside[sink, t, k, lit_enc, off_enc, mat_enc, states[..]];
                set lit_state = states[0];
                set off_state = states[1];
                set mat_state = states[2];
                if[k < 0] { break; };
            };
            expr l     = t[k * 3] as i64;
            expr m     = t[k * 3 + 1] as i64;
            expr value = t[k * 3 + 2] as i64;
            expr lc    = l >> 24;
            expr mc    = m >> 24;
            expr oc    = high_bit[value];
            if[k == count - 1] {
                set mat_state = mat_enc.first[mc];
                set off_state = off_enc.first[oc];
                set lit_state = lit_enc.first[lc];
            } else {
                // the three together are 26 bits at most
                expr on     = off_enc.bits_out[off_state, oc];
                expr mn     = mat_enc.bits_out[mat_state, mc];
                expr ln     = lit_enc.bits_out[lit_state, lc];
                expr low    = off_state & ((1 << on) - 1);
                expr middle = (mat_state & ((1 << mn) - 1)) << on;
                expr high   = (lit_state & ((1 << ln) - 1)) << (on + mn);
                sink.put[(low | middle | high) as u64, on + mn + ln];
                set off_state = off_enc.former[off_state, on, oc];
                set mat_state = mat_enc.former[mat_state, mn, mc];
                set lit_state = lit_enc.former[lit_state, ln, lc];
            };
            expr lit_bits = (l >> 16) & 255;
            expr more     = lit_bits + ((m >> 16) & 255);
            expr extra    = (l & 65535) | ((m & 65535) << lit_bits);
            expr rest     = value - (1 << oc);
            if[more + oc <= 56] {
                sink.put[(extra | (rest << more)) as u64, more + oc];
            } else {
                sink.put[extra as u64, more];
                sink.put[rest as u64, oc];
            };
            set k -= 1;
        };
        mat_enc.finish[sink, mat_state];
        off_enc.finish[sink, off_state];
        lit_enc.finish[sink, lit_state];
        sink.put[1, 1];
        set at = sink.align[];
        if[sink.full] { return 0; };
        return at;
    }

    // The literals section; returns its length, or -1 when it does not fit.
    private op write_literals[self: Encoder, dst: mut slice[u8]] return[i64] {
        expr n    = self.lit_len;
        expr lits = self.literals[0 until n];
        expr cap  = dst.len as i64;
        if[cap < 5] { return 0 - 1; };
        if[n >= 32] {
            // the head has room for both lengths, 10, 14 or 18 bits each
            mut head: i64 = 5;
            mut bits: i64 = 18;
            mut form: i64 = 3;
            if[n < 1024] {
                set head = 3;
                set bits = 10;
                set form = (n >= 256) as i64;
            } elif[n < 16384] {
                set head = 4;
                set bits = 14;
                set form = 2;
            };
            expr end = encode_literals[lits, form != 0, dst[0 until if_less[cap, head + n]], head];
            if[end > 0 && end < n] {
                expr word = 2 | (form << 2) | (n << 4) | ((end - head) << (4 + bits));
                over[k = 0 until head] { set dst[k] = ((word >> (k * 8)) & 255) as u8; };
                return end;
            };
        };
        expr same   = n > 3 && all_same[lits, 0, n];
        expr kind   = same as i64;
        mut at: i64 = 1;
        if[n < 32] {
            set dst[0] = (kind | (n << 3)) as u8;
        } elif[n < 4096] {
            store16[dst, 0, (kind | 4 | (n << 4)) as u32];
            set at = 2;
        } else {
            expr word = kind | 12 | (n << 4);
            store16[dst, 0, (word & 65535) as u32];
            set dst[2] = (word >> 16) as u8;
            set at     = 3;
        };
        if[same] {
            set dst[at] = lits[0];
            return at + 1;
        };
        if[n > cap - at] { return 0 - 1; };
        copy_bytes[dst, at, lits, 0, n];
        return at + n;
    }
}

/*
 * Encoder.block's writing of sequences, from number `last` down, for as long
 * as sixteen bytes of room are left; returns the number of the first one not
 * written, or -1. Nothing is called in here, so all stays in registers.
 *
 * Two words a sequence are stored, each eight bytes long, and the room for
 * them is what the loop asks for. The codes in t are Encoder.block's, below
 * the sizes of the tables; the offset's is below 32; a state is one of 512 at
 * most, and the encoders were built from counts of these very codes, so what
 * they lead to is a state again.
 */
private func write_inside[
    sink: bitsink::BitSink,
    t: slice[u32],
    last: i64,
    lit_enc: FseEncoder,
    off_enc: FseEncoder,
    mat_enc: FseEncoder,
    states: mut slice[i64],
] return[i64] {
    if[last < 0 || last * 3 + 2 >= (t.len as i64) || states.len < 3 || sink.data.len < 16] { return last; };
    @unsafe {
        expr dst_at     = bitcast[addr[sink.data[0]], i64];
        expr room       = dst_at +% (sink.data.len as i64) -% 16;
        expr first      = bitcast[addr[t[0]], i64];
        expr lit_states = bitcast[addr[lit_enc.states[0]], i64];
        expr lit_bits   = bitcast[addr[lit_enc.bits[0]], i64];
        expr lit_find   = bitcast[addr[lit_enc.find[0]], i64];
        expr off_states = bitcast[addr[off_enc.states[0]], i64];
        expr off_bits   = bitcast[addr[off_enc.bits[0]], i64];
        expr off_find   = bitcast[addr[off_enc.find[0]], i64];
        expr mat_states = bitcast[addr[mat_enc.states[0]], i64];
        expr mat_bits   = bitcast[addr[mat_enc.bits[0]], i64];
        expr mat_find   = bitcast[addr[mat_enc.find[0]], i64];
        expr ones       = 0 - 1;
        mut out         = dst_at +% sink.at;
        mut acc         = sink.acc;
        mut held        = sink.count;
        mut lit_state   = states[0];
        mut off_state   = states[1];
        mut mat_state   = states[2];
        mut at          = first +% last *% 12;
        limit[at >= first && out <= room] {
            expr l     = deref[raw_at[at], u32] as i64;
            expr m     = deref[raw_at[at +% 4], u32] as i64;
            expr value = deref[raw_at[at +% 8], u32] as i64;
            expr lc    = l >> 24;
            expr mc    = m >> 24;
            expr oc    = 63 -% integers::clz[value as[truncate, u64]];
            expr ln    = (l >> 16) & 255;
            expr more  = ln +% ((m >> 16) & 255);
            if[more +% oc > 56] { break; }; // not with windows of 2^23

            // the low bits of the states, 26 at most, on top of 7
            expr on       = (off_state +% deref[raw_at[off_bits +% (oc << 3)], i64]) >> 16;
            expr off_rest = off_state >> on;
            set acc       = acc | (((off_state ^^ (off_rest << on)) as[truncate, u64]) << (held as[truncate, u64]));
            set held      = held +% on;
            set off_state = deref[
                raw_at[off_states +% ((off_rest +% deref[
                    raw_at[off_find +% (oc << 3)],
                    i64,
                ]) << 1)],
                u16,
            ] as i64;
            expr mn       = (mat_state +% deref[raw_at[mat_bits +% (mc << 3)], i64]) >> 16;
            expr mat_rest = mat_state >> mn;
            set acc       = acc | (((mat_state ^^ (mat_rest << mn)) as[truncate, u64]) << (held as[truncate, u64]));
            set held      = held +% mn;
            set mat_state = deref[
                raw_at[mat_states +% ((mat_rest +% deref[
                    raw_at[mat_find +% (mc << 3)],
                    i64,
                ]) << 1)],
                u16,
            ] as i64;
            expr sn       = (lit_state +% deref[raw_at[lit_bits +% (lc << 3)], i64]) >> 16;
            expr lit_rest = lit_state >> sn;
            set acc       = acc | (((lit_state ^^ (lit_rest << sn)) as[truncate, u64]) << (held as[truncate, u64]));
            set held      = held +% sn;
            set lit_state = deref[
                raw_at[lit_states +% ((lit_rest +% deref[
                    raw_at[lit_find +% (lc << 3)],
                    i64,
                ]) << 1)],
                u16,
            ] as i64;

            expr extra = (l & 65535) | ((m & 65535) << ln) | ((value & ~(ones << oc)) << more);
            if[held +% more +% oc > 63] {
                poke64[out, acc];
                set out  = out +% (held >> 3);
                set acc  = acc >> ((held & ~7) as[truncate, u64]);
                set held = held & 7;
            };
            set acc  = acc | ((extra as[truncate, u64]) << (held as[truncate, u64]));
            set held = held +% more +% oc;
            poke64[out, acc];
            set out  = out +% (held >> 3);
            set acc  = acc >> ((held & ~7) as[truncate, u64]);
            set held = held & 7;
            set at   = at -% 12;
        };
        set sink.at    = out -% dst_at;
        set sink.acc   = acc;
        set sink.count = held;
        set states[0]  = lit_state;
        set states[1]  = off_state;
        set states[2]  = mat_state;
        if[at < first] { return 0 - 1; };
        return (at -% first) / 12;
    };
}

// 256 * log2(v), near enough to compare costs
private func log2_scaled[v: i64] return[i64] {
    expr h = high_bit[v];
    expr f = ((v << 16) >> h) - 65536; // the fraction, of 65536
    return h * 256 + ((f + ((f * (65536 - f)) >> 16) * 22 / 64) >> 8);
}

// Set up the cheapest table for these codes and write what the decoder needs
// for it. Returns its mode.
private func pick_table[
    enc: FseEncoder,
    sink: bitsink::BitSink,
    freqs: slice[u32],
    total: i64,
    default_counts: slice[i16],
    default_log: i64,
    max_log: i64,
] return[i64] {
    mut kinds: i64 = 0;
    mut most: i64  = 0;
    over[s = 0 until freqs.len as i64] {
        if[freqs[s] != 0] {
            set kinds += 1;
            set most = s;
        };
    };
    if[kinds == 1 && total > 2] {
        sink.put[most as u64, 8];
        enc.set_single[most];
        return TABLE_RLE;
    };
    expr log = table_log[total, kinds, max_log];
    mut counts: array[i16, 64];
    normalize[freqs, total, log, counts[..]];
    // in 256ths of a bit; a table takes about five bits a kind to send
    mut own_cost: i64     = (8 + kinds * 5) * 256;
    mut default_cost: i64 = 0;
    over[s = 0 until freqs.len as i64] {
        expr f = freqs[s] as i64;
        if[f != 0] {
            set own_cost += f * (log * 256 - log2_scaled[counts[s] as i64]);
            if[s >= (default_counts.len as i64)] {
                set default_cost = 1 << 40;
            } else {
                mut c = default_counts[s] as i64;
                if[c < 1] { set c = 1; };
                set default_cost += f * (default_log * 256 - log2_scaled[c]);
            };
        };
    };
    if[default_cost <= own_cost] {
        enc.build[default_counts, default_log];
        return TABLE_DEFAULT;
    };
    write_counts[sink, counts[0 until most + 1], log];
    enc.build[counts[0 until most + 1], log];
    return TABLE_COMPRESSED;
}
