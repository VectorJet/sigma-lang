/*
 * compiler/infrastructure/lexer/rawblock.sig — the raw bodies of @asm { ... },
 * @sigil { ... } and internc { ... } (book 15.8, 26.4, 28.7).
 *
 *   lex_raw_body[open, se, raw_kind] -> one past the } that closes the { at open,
 *                                   or 0 when nothing closes it
 *
 * A raw body is passed through untouched, but finding its end means telling
 * structural braces from braces inside the body's own strings and comments,
 * so each raw_kind follows the syntax of what the body holds:
 *
 */
//   RAW_ASM    assembly (GNU as)  // and /* */ comments, "..." strings
//   RAW_SIGIL  sigIL               // and # comments, "..." strings
//   RAW_C      C                   // and /* */ comments, "..." and '...'
//
// In assembly # is not a comment (it is aarch64's immediate prefix), and a
// single quote is left alone (it appears in prose inside comments).

use[RAW_C, RAW_SIGIL from defs];
use[byte_of from rt];

const CH_LF: i64        = 10;
const CH_DQUOTE: i64    = 34;
const CH_HASH: i64      = 35;
const CH_SQUOTE: i64    = 39;
const CH_STAR: i64      = 42;
const CH_SLASH: i64     = 47;
const CH_BACKSLASH: i64 = 92;
const CH_LBRACE: i64    = 123;
const CH_RBRACE: i64    = 125;

// one past the quoted text starting at q (the quote); stops at the end of
// the line, where the body's own tool will complain
export func lr_skip_quoted[q: i64, se: i64, quote: i64] return[i64] {
    mut r: i64 = q +% 1;
    limit[r < se && byte_of[r] != quote && byte_of[r] != CH_LF][r +%= 1] {
        if[byte_of[r] == CH_BACKSLASH && r +% 1 < se] {
            set r +%= 1;
        };
    };
    if[r < se && byte_of[r] == quote] {
        return r +% 1;
    };
    return r;
}

export func lr_skip_line[q: i64, se: i64] return[i64] {
    mut r: i64 = q;
    limit[r < se && byte_of[r] != CH_LF][r +%= 1] {};
    return r;
}

// one past the */ of the block comment at q (not nested, as in C and GNU as)
export func lr_skip_block[q: i64, se: i64] return[i64] {
    mut r: i64 = q +% 2;
    limit[r +% 1 < se && (byte_of[r] != CH_STAR || byte_of[r +% 1] != CH_SLASH)][r +%= 1] {};
    if[r +% 1 < se] {
        return r +% 2;
    };
    return se;
}

export func lex_raw_body[open: i64, se: i64, raw_kind: i64] return[i64] {
    mut depth: i64 = 1;
    mut q: i64     = open +% 1;
    limit[q < se] {
        expr c    = byte_of[q];
        expr next = lex_next_byte[q, se];
        if[c == CH_SLASH && next == CH_SLASH] {
            set q = lr_skip_line[q, se];
        } elif[c == CH_SLASH && next == CH_STAR && raw_kind != RAW_SIGIL] {
            set q = lr_skip_block[q, se];
        } elif[c == CH_HASH && raw_kind == RAW_SIGIL] {
            set q = lr_skip_line[q, se];
        } elif[c == CH_DQUOTE] {
            set q = lr_skip_quoted[q, se, CH_DQUOTE];
        } elif[c == CH_SQUOTE && raw_kind == RAW_C] {
            set q = lr_skip_quoted[q, se, CH_SQUOTE];
        } elif[c == CH_LBRACE] {
            set depth += 1;
            set q +%= 1;
        } elif[c == CH_RBRACE] {
            set depth -= 1;
            set q +%= 1;
            if[depth == 0] {
                return q;
            };
        } else {
            set q +%= 1;
        };
    };
    return 0;
}

// the byte after q, or 0 at the end
export func lex_next_byte[q: i64, se: i64] return[i64] {
    if[q +% 1 >= se] {
        return 0;
    };
    return byte_of[q +% 1];
}
