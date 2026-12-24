/*
 * std/comp/wire — the byte-level work every codec here shares: word loads
 * and stores at any offset of a slice, copying a match over itself, and
 * measuring how far two positions agree.
 *
 * Every function checks its range once and then moves whole words, so a
 * codec stays in safe code without paying for a bounds check per byte.
 */

mode[functional];

use[std::core::bytes];
use[std::core::integers];
use[raw_at from std::core::memory];

// the target loads a word from any address
const UNALIGNED: bool = @ctx[].target == "amd64" || @ctx[].target == "arm64";

internal func load16[s: slice[u8], at: i64] return[u32] {
    return (s[at] as u32) | ((s[at + 1] as u32) << 8);
}

// Both ends of the word are checked, which leaves nothing between them to go
// wrong; +% keeps an absurd offset a bounds error.
internal func load32[s: slice[u8], at: i64] return[u32] {
    expr _last = s[at +% 3];
    @unsafe { return peek32[bitcast[addr[s[at]], i64]]; };
}

internal func load64[s: slice[u8], at: i64] return[u64] {
    expr _last = s[at +% 7];
    @unsafe { return peek64[bitcast[addr[s[at]], i64]]; };
}

// unsafe: the word at the integer address 'at' must be readable
internal isolated @unsafe func peek32[at: i64] return[u32] {
    if[UNALIGNED] { return deref[raw_at[at], u32]; };
    return bytes::read_le32[at];
}

// unsafe: the word at the integer address 'at' must be readable
internal isolated @unsafe func peek64[at: i64] return[u64] {
    if[UNALIGNED] { return deref[raw_at[at], u64]; };
    return bytes::read_le64[at];
}

// unsafe: the word at the integer address 'at' must be writable
internal isolated @unsafe func poke64[at: i64, v: u64] {
    if[UNALIGNED] {
        set deref[raw_at[at], u64] = v;
        return;
    };
    bytes::write_le64[at, v];
}

internal func store16[d: mut slice[u8], at: i64, v: u32] {
    set d[at]     = (v & 255) as u8;
    set d[at + 1] = ((v >> 8) & 255) as u8;
}

internal func store32[d: mut slice[u8], at: i64, v: u32] {
    store16[d, at, v & 65535];
    store16[d, at + 2, v >> 16];
}

internal func store64[d: mut slice[u8], at: i64, v: u64] {
    expr _last = d[at +% 7];
    @unsafe { poke64[bitcast[addr[d[at]], i64], v]; };
}

// n bytes of src from `from_at` to d at `at`; the caller has checked neither
// range, a bad one traps. The two slices may be the same memory only when
// the destination is at or below the source.
internal func copy_bytes[d: mut slice[u8], at: i64, src: slice[u8], from_at: i64, n: i64] {
    if[n <= 0] { return; };
    expr to_part   = d[at until at + n];
    expr from_part = src[from_at until from_at + n];
    @unsafe {
        bytes::copy[bitcast[addr[to_part[0]], i64], bitcast[addr[from_part[0]], i64], n];
    };
}

// The same for the short runs a decoder places by the million: whole words
// are written, so up to 7 bytes after the run may be scribbled on, but never
// at or past `room`.
internal func copy_near[d: mut slice[u8], at: i64, src: slice[u8], from_at: i64, n: i64, room: i64] {
    if[UNALIGNED && n <= 32 && (at | from_at | n) >= 0 && at +% n +% 8 <= room && room <= (d.len as i64) &&
        from_at +% n +% 8 <= (src.len as i64)] {
        @unsafe {
            expr to_at = bitcast[addr[d[0]], i64] +% at;
            expr of_at = bitcast[addr[src[0]], i64] +% from_at;
            mut i: i64 = 0;
            limit[i < n] {
                poke64[to_at +% i, peek64[of_at +% i]];
                set i = i +% 8;
            };
        };
        return;
    };
    copy_bytes[d, at, src, from_at, n];
}

/*
 * Append an LZ77 match: n bytes at `at`, each the byte `distance` before it.
 * Whole words are written, so up to 7 bytes after the match may be
 * scribbled on, but never at or past `room`. The caller has checked
 * 1 <= distance <= at and at + n <= room; anything else traps.
 */
internal func copy_match[d: mut slice[u8], at: i64, distance: i64, n: i64, room: i64] {
    if[UNALIGNED && distance >= 8 && distance <= at && n >= 0 && at +% n +% 8 <= room && room <= (d.len as i64)] {
        @unsafe {
            mut to_at = bitcast[addr[d[0]], i64] +% at;
            expr stop = to_at +% n;
            if[distance >= 32] {
                limit[to_at +% 32 <= stop] {
                    expr of_at = to_at -% distance;
                    poke64[to_at, peek64[of_at]];
                    poke64[to_at +% 8, peek64[of_at +% 8]];
                    poke64[to_at +% 16, peek64[of_at +% 16]];
                    poke64[to_at +% 24, peek64[of_at +% 24]];
                    set to_at = to_at +% 32;
                };
            };
            limit[to_at < stop] {
                poke64[to_at, peek64[to_at -% distance]];
                set to_at = to_at +% 8;
            };
        };
        return;
    };
    copy_match_slow[d, at, distance, n, room];
}

// A distance under a word, or too little room to scribble on.
private func copy_match_slow[d: mut slice[u8], at: i64, distance: i64, n: i64, room: i64] {
    expr stop = at + n;
    mut i     = at;
    if[distance > 0 && distance < 8 && n > 16] {
        // spell the period out until it is a word or longer, or four of them
        mut gap = distance;
        limit[gap < 8 || (gap < 32 && n > 256)] { set gap += distance; };
        limit[i < at + gap - distance] {
            set d[i] = d[i - distance];
            set i += 1;
        };
        if[stop + 8 <= room] {
            copy_match[d, i, gap, stop - i, room];
            return;
        };
        copy_match[d, i, gap, stop - i - 8, room];
        set i = stop - 8;
    };
    if[UNALIGNED && distance >= 8 && distance <= at && n > 16 && at >= 0 && stop <= room && room <= (d.len as i64)] {
        // it ends at the edge: all but the last eight bytes have room
        copy_match[d, i, distance, n - 8, room];
        set i = stop - 8;
    };
    limit[i < stop] {
        set d[i] = d[i - distance];
        set i += 1;
    };
}

internal func if_less[a: i64, b: i64] return[i64] {
    if[a < b] { return a; };
    return b;
}

// how many bytes from a and from b agree, a < b, looking no further than `end`
internal func match_len[s: slice[u8], a: i64, b: i64, end: i64] return[i64] {
    mut n: i64 = 0;
    if[b >= end] { return 0; };
    expr _first = s[a];
    expr _last  = s[end - 1];
    if[UNALIGNED && a < b] {
        @unsafe {
            expr base_at = bitcast[addr[s[0]], i64];
            limit[b +% n +% 8 <= end] {
                expr diff = deref[raw_at[base_at +% a +% n], u64] ^^ deref[raw_at[base_at +% b +% n], u64];
                if[diff != 0] {
                    return n + (integers::ctz[diff] >> 3);
                };
                set n = n +% 8;
            };
        };
    };
    limit[b + n < end && s[a + n] == s[b + n]] {
        set n += 1;
    };
    return n;
}
