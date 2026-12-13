/*
 * compiler/infrastructure/lexer/quoted.sig — string, character and byte
 * literals (book 4.4, 28.7).
 *
 *   lex_string[p, se, escapes] -> one past the string at p ("...", """...""",
 *                                 or the quote of r"..." with escapes 0)
 *   lex_char[p, se, is_byte]   -> one past the 'c' (or b'c', p at the quote)
 *
 * Escapes: \n \t \r \0 \\ \" \' and \xNN. Errors carry the position of the
 * offending text itself, also inside a string that spans lines:
 *
 *   L002  no closing quote on the line (or, for """, in the file)
 *   L005  an unknown escape (\u{...} is reserved for a later version)
 *   L006  \x not followed by two hexadecimal digits
 *   L013  a character literal that is not one character ('', 'ab'), or a
 *         byte literal that is not one byte (b'', b'ab', b'Ā')
 *   L015  a backslash at the end of a line (Sigma has no line continuation)
 *         or at the end of the file
 *   W040  a bidirectional control inside a string (it reorders the text)
 */

use[buf_byte, buf_cstr, buf_cstr_copy, buf_mem, buf_new, byte_of, cstr_addr, cstr_at, range_is from rt];
use[zork_actual, zork_insert, zork_note, zork_remove, zork_what, zork_where from sigma::zork::context];
use[
    hex_val,
    is_ident_char,
    lex_error_at,
    lex_error_span,
    lex_warn_at,
    from sigma::compiler::infrastructure::lexer::scanner
];
use[
    lex_cp_label,
    lex_cp_name,
    lex_trouble,
    lex_utf8_cp,
    lex_utf8_len,
    from sigma::compiler::infrastructure::lexer::unicode
];
use[lex_hex_digit from sigma::compiler::infrastructure::lexer::source];

const CH_LF: i64        = 10;
const CH_DQUOTE: i64    = 34;
const CH_SQUOTE: i64    = 39;
const CH_BACKSLASH: i64 = 92;
const CP_BIDI: i64      = 3;

// the escape at q (the backslash): its length, or 0 when the file ends
// there (L015). A backslash before a line break is L015 too, and the literal
// is read on as if the line went on.
export func lex_escape[q: i64, se: i64] return[i64] {
    if[q +% 1 >= se] {
        zork_note["A backslash starts an escape, and the file ends before one."];
        lex_error_at["L015", "Incomplete escape at the end of the file", q];
        return 0;
    };
    expr e = byte_of[q +% 1];
    if[e == CH_LF || e == 13] {
        // reported, then read as if the line went on, so the next line does
        // not turn into a second, made-up error
        lex_error_at["L015", "Backslash at the end of a line inside a literal", q];
        if[e == 13 && q +% 2 < se && byte_of[q +% 2] == CH_LF] {
            return 3;
        };
        return 2;
    };
    if[e == 110 || e == 116 || e == 114 || e == 48 || e == CH_BACKSLASH || e == CH_DQUOTE || e == CH_SQUOTE] {
        return 2;
    };
    if[e == 120] {
        if[q +% 3 < se && hex_val[byte_of[q +% 2]] >= 0 && hex_val[byte_of[q +% 3]] >= 0] {
            return 4;
        };
        mut end: i64 = q +% 2;
        limit[end < se && end < q +% 4 && is_ident_char[byte_of[end]] == 1][end +%= 1] {};
        lex_error_span["L006", "Malformed hex escape", q, end];
        return end -% q;
    };
    if[e == 117] {
        zork_note["Unicode escapes (\\u{...}) are reserved for a later version (book 4.4)."];
    };
    expr len = 1 +% lex_seq_len[q +% 1, se];
    // the fix: a literal backslash is \\, so '\q' becomes '\\q'
    expr fr = buf_new[16];
    buf_byte[fr, 39];
    buf_mem[fr, q, len];
    buf_byte[fr, 39];
    zork_remove[buf_cstr_copy[fr]];
    expr fi = buf_new[16];
    buf_byte[fi, 39];
    buf_byte[fi, 92];
    buf_mem[fi, q, len];
    buf_byte[fi, 39];
    zork_insert[cstr_at[buf_cstr_copy[fi]]];
    lex_error_span["L005", "Unknown escape sequence", q, q +% len];
    return len;
}

// bytes of the UTF-8 character at q (1 for ASCII); the source is valid UTF-8
export func lex_seq_len[q: i64, se: i64] return[i64] {
    expr n = lex_utf8_len[q, se];
    if[n == 0] {
        return 1;
    };
    return n;
}

// W040 for a bidirectional control at q inside a string or comment; returns
// the length of the character at q
export func lex_check_bidi[q: i64, se: i64, where_text: cstr] return[i64] {
    expr where = cstr_addr[where_text];
    expr n     = lex_seq_len[q, se];
    if[n > 1] {
        expr cp = lex_utf8_cp[q];
        if[lex_trouble[cp] == CP_BIDI] {
            expr b = buf_new[64];
            buf_cstr[b, "Bidirectional control "];
            lex_cp_label[b, cp];
            buf_cstr[b, " in a "];
            buf_cstr[b, where_text];
            zork_what[lex_cp_name[cp]];
            // where it is, and the repair: a comment drops it, a string
            // spells it as escapes so it is visible (book 28.7)
            expr wb = buf_new[32];
            buf_cstr[wb, "a "];
            buf_cstr[wb, where_text];
            zork_where[buf_cstr_copy[wb]];
            expr rb = buf_new[32];
            buf_cstr[rb, "the "];
            lex_cp_label[rb, cp];
            buf_cstr[rb, " control"];
            zork_remove[buf_cstr_copy[rb]];
            if[range_is[where, 6, "string"] == 1] {
                expr eb    = buf_new[32];
                mut i: i64 = 0;
                limit[i < n] {
                    expr by = byte_of[q +% i];
                    buf_cstr[eb, "\\x"];
                    buf_byte[eb, lex_hex_digit[by >> 4]];
                    buf_byte[eb, lex_hex_digit[by & 15]];
                    set i += 1;
                };
                zork_insert[cstr_at[buf_cstr_copy[eb]]];
            };
            lex_warn_at["W040", buf_cstr_copy[b], q];
        };
    };
    return n;
}

// "..." and '...' (quote is the delimiter): one past the closing quote; L002
// when the line ends first. Counts the characters (an escape is one) into
// G_units for lex_char.
mut G_units: i64 = 0;
mut G_wide: i64  = 0; // a non-ASCII character was counted

export func lex_quoted[p: i64, se: i64, quote: i64] return[i64] {
    set G_units = 0;
    set G_wide  = 0;
    mut q: i64  = p +% 1;
    limit[q < se] {
        mut d: i64 = 0;
        @unsafe {
            set d = deref[bitcast[q, rawptr], u8] as i64;
        };
        if[d == quote] {
            return q +% 1;
        };
        if[d == CH_LF] {
            break;
        };
        set G_units +%= 1;
        if[d == CH_BACKSLASH && q +% 1 < se && byte_of[q +% 1] == CH_LF] {
            set G_units -%= 1;
        };
        if[d == CH_BACKSLASH] {
            expr len = lex_escape[q, se];
            if[len == 0] {
                // the escape ended the literal; L015 said why
                return lex_line_end[q, se];
            };
            set q +%= len;
        } elif[d < 128] {
            set q +%= 1;
        } else {
            set G_wide = 1;
            set q +%= lex_check_bidi[q, se, "string"];
        };
    };
    lex_error_at["L002", "Unterminated string literal", p];
    return q;
}

// the end of the line q is on (the newline itself)
export func lex_line_end[q: i64, se: i64] return[i64] {
    mut e: i64 = q;
    limit[e < se && byte_of[e] != CH_LF][e +%= 1] {};
    return e;
}

// a character literal 'c' or byte literal b'c' (p at the quote)
export func lex_char[p: i64, se: i64, is_byte: i64] return[i64] {
    expr end = lex_quoted[p, se, CH_SQUOTE];
    if[end <= p +% 1 || byte_of[end -% 1] != CH_SQUOTE] {
        return end; // unterminated: L002 or L015 already
    };
    mut start: i64 = p;
    mut kind: cstr = "character";
    if[is_byte == 1] {
        set start = p -% 1;
        set kind  = "byte";
    };
    zork_what[kind];
    if[G_units == 0] {
        zork_actual["nothing"];
        lex_error_span["L013", "Empty literal", start, end];
    } elif[G_units > 1] {
        zork_actual["more than one character"];
        lex_error_span["L013", "Literal holds more than one character:", start, end];
    } elif[is_byte == 1 && G_wide == 1] {
        zork_actual["a character that takes several bytes in UTF-8"];
        lex_error_span["L013", "Byte literal is not one byte:", start, end];
    } else {
        zork_what[cstr_at[0]];
    };
    return end;
}

// strings: """...""" (may span lines), r"..." (escapes 0: no escapes, ""
// stands for one quote), or "..."
export func lex_string[p: i64, se: i64, escapes: i64] return[i64] {
    if[p +% 2 < se && byte_of[p +% 1] == CH_DQUOTE && byte_of[p +% 2] == CH_DQUOTE] {
        return lex_long_string[p, se, escapes];
    };
    if[escapes == 0] {
        return lex_raw_string[p, se];
    };
    return lex_quoted[p, se, CH_DQUOTE];
}

export func lex_long_string[p: i64, se: i64, escapes: i64] return[i64] {
    mut q: i64 = p +% 3;
    limit[q < se] {
        if[q +% 2 < se && byte_of[q] == CH_DQUOTE && byte_of[q +% 1] == CH_DQUOTE && byte_of[q +% 2] == CH_DQUOTE] {
            return q +% 3;
        };
        if[byte_of[q] == CH_BACKSLASH && escapes == 1] {
            expr len = lex_escape[q, se];
            if[len == 0] {
                // a backslash before a line break: an error, but the string goes on
                set q +%= 1;
            } else {
                set q +%= len;
            };
        } else {
            set q +%= lex_check_bidi[q, se, "string"];
        };
    };
    lex_error_at["L002", "Unterminated string literal", p];
    return se;
}

export func lex_raw_string[p: i64, se: i64] return[i64] {
    mut q: i64 = p +% 1;
    limit[q < se && byte_of[q] != CH_LF] {
        if[byte_of[q] == CH_DQUOTE] {
            if[q +% 1 >= se || byte_of[q +% 1] != CH_DQUOTE] {
                return q +% 1;
            };
            set q +%= 2;
        } else {
            set q +%= lex_check_bidi[q, se, "string"];
        };
    };
    lex_error_at["L002", "Unterminated string literal", p];
    return q;
}
