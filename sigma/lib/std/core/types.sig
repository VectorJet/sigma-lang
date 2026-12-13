/*
 * std/core/types — shared vocabulary types and numeric limits (libsig core;
 * freestanding). Limits are constants because the language has no
 * per-type `T.max` yet; sizeof(T) is the compiler's own.
 *
 * Unsigned 64-bit maxima do not fit a literal (the compiler reads literals
 * as i64), so U64_MAX is built from its halves by u64_max[].
 */

mode[functional];

// ---- limits ----------------------------------------------------------------------

const I8_MIN: i64  = 0 - 128;
const I8_MAX: i64  = 127;
const I16_MIN: i64 = 0 - 32768;
const I16_MAX: i64 = 32767;
const I32_MIN: i64 = 0 - 2147483648;
const I32_MAX: i64 = 2147483647;
const I64_MAX: i64 = 9223372036854775807;
const I64_MIN: i64 = 0 - 9223372036854775807 - 1;

const U8_MAX: i64  = 255;
const U16_MAX: i64 = 65535;
const U32_MAX: i64 = 4294967295;

func u64_max[] return[u64] {
    return ((0xffffffff as u64) << 32) | (0xffffffff as u64);
}

// ---- sizes -----------------------------------------------------------------------

const KIB: i64 = 1024;
const MIB: i64 = 1048576;
const GIB: i64 = 1073741824;

const PAGE_SIZE: i64 = 4096;
// the target's word, from the toolchain context: 8 / 64 on the 64-bit
// targets, 4 / 32 on arm32
const WORD_BYTES: i64 = @ctx[].ptr_bytes;
const WORD_BITS: i64  = @ctx[].ptr_bytes * 8;

// ---- three-way comparison --------------------------------------------------------------

store[enum] Ordering {
    Less;
    Equal;
    Greater;
}

// any two values of one num type (book 1.2)
func ordering_of[T: num][a: T, b: T] return[Ordering] {
    if[a < b] {
        return Ordering.Less;
    };
    if[a > b] {
        return Ordering.Greater;
    };
    return Ordering.Equal;
}

// the Ordering as -1 / 0 / 1
func ordering_value[o: Ordering] return[i64] {
    return match o {
        Less => 0 - 1,
        Equal => 0,
        Greater => 1,
    };
}

func reverse_ordering[o: Ordering] return[Ordering] {
    return match o {
        Less => Ordering.Greater,
        Equal => Ordering.Equal,
        Greater => Ordering.Less,
    };
}

// ---- half-open range [start, end) ------------------------------------------------------------

store span {
    mut start: i64;
    mut end:   i64;

    op len[self: span] return[i64] {
        if[self.end < self.start] {
            return 0;
        };
        return self.end - self.start;
    }

    op is_empty[self: span] return[bool] {
        return self.end <= self.start;
    }

    op contains[self: span, v: i64] return[bool] {
        return v >= self.start && v < self.end;
    }
}

func span_new[start: i64, end: i64] return[span] {
    return span[start = start, end = end];
}
