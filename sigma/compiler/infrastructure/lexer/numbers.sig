/*
 * compiler/infrastructure/lexer/numbers.sig — number literals (book 4.1, 28.7).
 *
 *   lex_number[p, se] -> one past the literal at p (p at its first digit);
 *                        lex_number_is_float[] tells whether it was a float
 *
 *   integer   digits | 0x hexdigits | 0o octdigits | 0b bindigits
 *   float     digits . digits [exponent] | digits exponent
 *   exponent  (e | E) [+ | -] digits
 *
 * A digit separator _ goes between two digits, or right after a radix prefix
 * (0x_FF); 1_000_000 is one million. A literal reports at most one error, the
 * first problem in it, and its whole text is the context symbol:
 *
 *   L007  letters run into a decimal number      2name  12abc  42_u32
 *   L008  a second decimal point                 1.2.3  (1..5 is a range)
 *   L009  a radix prefix with no digits          0x  0b  0o_
 *   L010  a digit the radix does not have        0b102  0o89  0x1g
 *   L011  a misplaced separator                  42_  4__2  1._5  1.5_e2  1e_2
 *   L012  an exponent with no digits             1e  1e+  1.5e-
 */

use[buf_byte, buf_cstr, buf_cstr_copy, buf_new, byte_of, cstr_addr, cstr_at, cstr_eq from rt];
use[zork_actual, zork_expected, zork_what from sigma::zork::context];
use[
    hex_val,
    is_digit,
    is_ident_char,
    is_ident_start,
    lex_error_span,
    from sigma::compiler::infrastructure::lexer::scanner
];

const CH_PLUS: i64       = 43;
const CH_MINUS: i64      = 45;
const CH_DOT: i64        = 46;
const CH_UNDERSCORE: i64 = 95;

mut G_float: i64     = 0;    // the last literal was a float
mut G_bad: i64       = 0;    // the first problem: its code (C string), or 0
mut G_bad_what: cstr = null; // ... and what it is (context `what`)
mut G_bad_at: i64    = 0;    // ... and where

export func lex_number_is_float[] return[i64] {
    return G_float;
}

// note the first problem of the literal being scanned
export func ln_problem[code_text: cstr, what_text: cstr, at: i64] {
    expr code = cstr_addr[code_text];
    expr what = cstr_addr[what_text];
    if[G_bad == 0] {
        set G_bad      = code;
        set G_bad_what = cstr_at[what];
        set G_bad_at   = at;
    };
}

// the value of digit c in radix, or -1
export func ln_digit[c: i64, radix: i64] return[i64] {
    expr v = hex_val[c];
    if[v < 0 || v >= radix] {
        return 0 -% 1;
    };
    return v;
}

// a run of digits of radix with separators, from q; returns its end. A
// separator must sit between two digits (lead: or first, after a prefix).
export func ln_digits[q0: i64, se: i64, radix: i64, lead: i64] return[i64] {
    mut q: i64              = q0;
    mut last_was_digit: i64 = lead;
    limit[q < se][q +%= 1] {
        expr c = byte_of[q];
        if[c == CH_UNDERSCORE] {
            if[last_was_digit == 0] {
                ln_problem["L011", "two separators in a row", q];
            };
            set last_was_digit = 0;
            continue;
        };
        if[ln_digit[c, radix] < 0] {
            break;
        };
        set last_was_digit = 1;
    };
    // a separator at the end: misplaced, unless letters follow (42_u32 is a
    // literal suffix, reserved: L007 at the caller)
    if[q > q0 && byte_of[q -% 1] == CH_UNDERSCORE && ln_suffix_follows[q, se] == 0] {
        ln_problem["L011", ln_trailing_what[q, se], q -% 1];
    };
    return q;
}

// do letters (other than an exponent marker) follow at q?
export func ln_suffix_follows[q: i64, se: i64] return[i64] {
    if[q >= se || byte_of[q] >= 128 || is_ident_start[byte_of[q]] == 0] {
        return 0;
    };
    if[byte_of[q] == 'e' as i64 || byte_of[q] == 'E' as i64] {
        return 0;
    };
    return 1;
}

// what a separator just before q is in front of
export func ln_trailing_what[q: i64, se: i64] return[cstr] {
    if[q < se && (byte_of[q] == 'e' as i64 || byte_of[q] == 'E' as i64)] {
        return "a separator before the exponent";
    };
    if[q < se && byte_of[q] == CH_DOT] {
        return "a separator before the decimal point";
    };
    return "a trailing separator";
}

// the radix named by the prefix character after 0, or 0 for none
export func ln_radix[c: i64] return[i64] {
    if[c == 120 || c == 88] {
        return 16;
    };
    if[c == 111 || c == 79] {
        return 8;
    };
    if[c == 98 || c == 66] {
        return 2;
    };
    return 0;
}

export func ln_radix_name[radix: i64] return[cstr] {
    if[radix == 16] {
        return "hexadecimal";
    };
    if[radix == 8] {
        return "octal";
    };
    return "binary";
}

export func ln_radix_digits[radix: i64] return[cstr] {
    if[radix == 16] {
        return "0 to 9 and a to f";
    };
    if[radix == 8] {
        return "0 to 7";
    };
    return "0 and 1";
}

// an ASCII letter, digit or _ (a non-ASCII character ends a number; the
// next token deals with it)
export func ln_word_char[c: i64] return[i64] {
    if[c >= 128] {
        return 0;
    };
    return is_ident_char[c];
}

// the end of the word starting at q: ASCII letters, digits and _
export func ln_word_end[q: i64, se: i64] return[i64] {
    mut e: i64 = q;
    limit[e < se && ln_word_char[byte_of[e]] == 1][e +%= 1] {};
    return e;
}

// 0x / 0o / 0b literals; p at the 0
export func ln_radix_literal[p: i64, se: i64, radix: i64] return[i64] {
    expr digits        = p +% 2;
    expr q             = ln_digits[digits, se, radix, 1];
    mut has_digit: i64 = 0;
    mut k: i64         = digits;
    limit[k < q][k +%= 1] {
        if[byte_of[k] != CH_UNDERSCORE] {
            set has_digit = 1;
        };
    };
    if[q < se && ln_word_char[byte_of[q]] == 1] {
        // a digit or letter this radix does not have
        expr b = buf_new[48];
        buf_byte[b, 39];
        buf_byte[b, byte_of[q]];
        buf_cstr[b, "' is not a "];
        buf_cstr[b, ln_radix_name[radix]];
        buf_cstr[b, " digit"];
        set G_bad = 0;
        ln_problem["L010", cstr_at[buf_cstr_copy[b]], q];
        zork_expected[ln_radix_name[radix]];
        zork_actual[ln_radix_digits[radix]];
        return ln_word_end[q, se];
    };
    if[has_digit == 0] {
        set G_bad = 0;
        ln_problem["L009", ln_radix_name[radix], q];
        zork_expected[ln_radix_name[radix]];
    };
    return q;
}

// decimal integers and floats; p at the first digit
export func ln_decimal_literal[p: i64, se: i64] return[i64] {
    mut q: i64 = ln_digits[p, se, 10, 0];
    // fraction: a point followed by a digit (1.5), or by a separator (1._5)
    if[q +% 1 < se && byte_of[q] == CH_DOT && is_digit[byte_of[q +% 1]] == 1] {
        set G_float = 1;
        set q       = ln_digits[q +% 1, se, 10, 0];
    } elif[q +% 2 < se && byte_of[q] == CH_DOT && byte_of[q +% 1] == CH_UNDERSCORE && is_digit[byte_of[q +% 2]] == 1] {
        set G_float = 1;
        ln_problem["L011", "a separator right after the decimal point", q +% 1];
        set q = ln_digits[q +% 2, se, 10, 0];
    };
    // a second point followed by a digit: 1.2.3 (but 1..5 is a range)
    if[G_float == 1 && q +% 1 < se && byte_of[q] == CH_DOT && is_digit[byte_of[q +% 1]] == 1] {
        ln_problem["L008", "more than one decimal point", q];
        limit[q +% 1 < se && byte_of[q] == CH_DOT && is_digit[byte_of[q +% 1]] == 1] {
            set q = ln_digits[q +% 1, se, 10, 0];
        };
    };
    if[q < se && (byte_of[q] == 'e' as i64 || byte_of[q] == 'E' as i64)] {
        set q = ln_exponent[q, se];
    };
    if[q < se && ln_word_char[byte_of[q]] == 1] {
        ln_problem["L007", "letters", q];
        return ln_word_end[q, se];
    };
    return q;
}

// e / E at q: the exponent, or the problem with it. Returns the new end.
export func ln_exponent[q: i64, se: i64] return[i64] {
    mut r: i64      = q +% 1;
    mut signed: i64 = 0;
    if[r < se && (byte_of[r] == CH_PLUS || byte_of[r] == CH_MINUS)] {
        set r +%= 1;
        set signed = 1;
    };
    if[r < se && is_digit[byte_of[r]] == 1] {
        set G_float = 1;
        return ln_digits[r, se, 10, 0];
    };
    if[r < se && byte_of[r] == CH_UNDERSCORE] {
        ln_problem["L011", "a separator right after the exponent marker", r];
        set G_float = 1;
        return ln_word_end[r, se];
    };
    if[signed == 1 || r >= se || ln_word_char[byte_of[r]] == 0] {
        ln_problem["L012", "an exponent marker with no digits after it", q];
        set G_float = 1;
        return r;
    };
    // 2em: letters, not an exponent (L007 at the caller)
    return q;
}

// scan the number literal at p and report its first problem
export func lex_number[p: i64, se: i64] return[i64] {
    set G_float = 0;
    set G_bad   = 0;
    mut e: i64  = 0;
    expr radix  = ln_radix_after_zero[p, se];
    if[radix != 0] {
        set e = ln_radix_literal[p, se, radix];
    } else {
        set e = ln_decimal_literal[p, se];
    };
    if[G_bad != 0] {
        ln_report[p, e];
    };
    return e;
}

export func ln_radix_after_zero[p: i64, se: i64] return[i64] {
    if[byte_of[p] != '0' as i64 || p +% 1 >= se] {
        return 0;
    };
    return ln_radix[byte_of[p +% 1]];
}

// the literal's first problem, with the literal as the context symbol
export func ln_report[p: i64, e: i64] {
    zork_what[G_bad_what];
    if[cstr_eq[G_bad, "L007"] == 1] {
        lex_error_span[cstr_at[G_bad], "Malformed number", p, e];
    } elif[cstr_eq[G_bad, "L008"] == 1] {
        lex_error_span[cstr_at[G_bad], "Malformed float literal", p, e];
    } elif[cstr_eq[G_bad, "L009"] == 1] {
        lex_error_span[cstr_at[G_bad], "No digits after the radix prefix of", p, e];
    } elif[cstr_eq[G_bad, "L010"] == 1] {
        lex_error_span[cstr_at[G_bad], "Invalid digit in", p, e];
    } elif[cstr_eq[G_bad, "L011"] == 1] {
        lex_error_span[cstr_at[G_bad], "Misplaced digit separator in", p, e];
    } else {
        lex_error_span[cstr_at[G_bad], "Missing exponent digits in", p, e];
    };
}
