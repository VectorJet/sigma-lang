/*
 * compiler/infrastructure/lexer/source.sig — checks on the source as a whole,
 * before any token is scanned (book 28.7).
 *
 *   lex_check_source[data, n] -> the offset tokens start at (3 after a UTF-8
 *                                byte order mark, else 0)
 *
 * A source file is UTF-8 with LF or CRLF line endings:
 *   - a byte order mark at the very start is skipped;
 *   - each invalid UTF-8 sequence is L014 (a stray continuation byte, a
 *     truncated sequence, an overlong encoding, a surrogate, past U+10FFFF);
 *   - a carriage return that is not part of CRLF is L017, reported once: a file
 *     with old Mac line endings would otherwise lex as a single line.
 * The scanner trusts the encoding after this pass, so the tokens never see a
 * broken sequence. lex_source stops after this pass when it found errors.
 */

use[buf_byte, buf_cstr, buf_cstr_copy, buf_new, byte_of, cstr_at from rt];
use[zork_note, zork_what from sigma::zork::context];
use[lex_error_at from sigma::compiler::infrastructure::lexer::scanner];
use[lex_utf8_len from sigma::compiler::infrastructure::lexer::unicode];

const CH_LF: i64 = 10;
const CH_CR: i64 = 13;

// eight bytes at a time: ONES is 0x0101010101010101, ONES * 128 the high
// bits; (t - ONES) & ~t & high is nonzero when a byte of t is zero
const ONES: i64 = 72340172838076673;

export func lex_check_source[data: i64, n: i64] return[i64] {
    expr end       = data +% n;
    mut start: i64 = 0;
    if[n >= 3 && byte_of[data] == 239 && byte_of[data +% 1] == 187 && byte_of[data +% 2] == 191] {
        set start = 3;
    };
    expr high            = ONES *% 128;
    expr crs             = ONES *% CH_CR;
    mut p: i64           = data +% start;
    mut cr_reported: i64 = 0;
    limit[p < end] {
        // the common case: aligned words of ASCII without a CR, in a loop of
        // their own
        if[(p & 7) == 0] {
            expr p0 = p;
            @unsafe {
                limit[p +% 8 <= end] {
                    expr w = deref[bitcast[p, rawptr], i64];
                    // no high bit, and no byte equal to CR (the zero-byte test on w ^^ CR...CR)
                    expr t = w ^^ crs;
                    if[((w & high) | ((t -% ONES) & ~t & high)) != 0] {
                        break;
                    };
                    set p +%= 8;
                };
            };
            if[p != p0] {
                continue;
            };
        };
        mut c: i64 = 0;
        @unsafe {
            set c = deref[bitcast[p, rawptr], u8] as i64;
        };
        if[c == CH_CR && cr_reported == 0 && (p +% 1 >= end || byte_of[p +% 1] != CH_LF)] {
            zork_note["Sigma sources use LF (or CRLF) line endings; convert this file to LF."];
            lex_error_at["L017", "Bare carriage return: this file uses CR line endings", p];
            set cr_reported = 1;
        };
        if[c < 128] {
            set p +%= 1;
            continue;
        };
        expr len = lex_utf8_len[p, end];
        if[len == 0] {
            lex_bad_utf8[p, end];
            set p +%= 1;
            limit[p < end && byte_of[p] >= 128 && byte_of[p] <= 191][p +%= 1] {};
            continue;
        };
        set p +%= len;
    };
    return start;
}

// L014 for the invalid UTF-8 at p, naming its first byte
export func lex_bad_utf8[p: i64, end: i64] {
    expr b = buf_new[64];
    buf_cstr[b, "Invalid UTF-8 in source: byte 0x"];
    expr c = byte_of[p];
    buf_byte[b, lex_hex_digit[c >> 4]];
    buf_byte[b, lex_hex_digit[c & 15]];
    if[c >= 128 && c <= 191] {
        zork_what["a continuation byte with no lead byte before it"];
    } elif[lex_utf8_truncated[p, end] == 1] {
        zork_what["a sequence that ends too early"];
    } else {
        zork_what["an overlong or out-of-range sequence"];
    };
    lex_error_at["L014", cstr_at[buf_cstr_copy[b]], p];
}

// does the sequence at p stop before the continuation bytes its lead byte
// announces?
export func lex_utf8_truncated[p: i64, end: i64] return[i64] {
    expr c     = byte_of[p];
    mut n: i64 = 0;
    if[c >= 194 && c <= 223] {
        set n = 2;
    } elif[c >= 224 && c <= 239] {
        set n = 3;
    } elif[c >= 240 && c <= 244] {
        set n = 4;
    } else {
        return 0;
    };
    mut i: i64 = 1;
    limit[i < n][i +%= 1] {
        if[p +% i >= end || byte_of[p +% i] < 128 || byte_of[p +% i] > 191] {
            return 1;
        };
    };
    return 0;
}

export func lex_hex_digit[d: i64] return[i64] {
    if[d < 10] {
        return 48 +% d;
    };
    return 55 +% d;
}
