// compiler/infrastructure/lexer/comments.sig — comments (book 4, 28.7).
//
//   lex_line_comment[p, se]  -> the newline ending the // comment at p (or se)
//   lex_block_comment[p, se] -> one past the */ closing the /* at p
//
// Block comments nest. An unclosed one is L003, at its opening /*. A
// bidirectional control inside a comment is W040: it can make the code
// around it read differently from what it is.

use[byte_of from rt];
use[lex_error_at from sigma::compiler::infrastructure::lexer::scanner];
use[lex_check_bidi from sigma::compiler::infrastructure::lexer::quoted];

const CH_LF: i64    = 10;
const CH_STAR: i64  = 42;
const CH_SLASH: i64 = 47;

const ONES: i64 = 72340172838076673; // 0x0101010101010101 (lexer/source)

export func lex_line_comment[p: i64, se: i64] return[i64] {
    expr high  = ONES *% 128;
    expr lfs   = ONES *% CH_LF;
    mut q: i64 = p +% 2;
    limit[q < se] {
        // an aligned word with no line feed and no non-ASCII byte: skip it
        if[(q & 7) == 0 && q +% 8 <= se] {
            mut w: i64 = 0;
            @unsafe {
                set w = deref[bitcast[q, rawptr], i64];
            };
            // no high bit, and no byte equal to LF (the zero-byte test on w ^^ LF...LF)
            expr t = w ^^ lfs;
            if[((w & high) | ((t -% ONES) & ~t & high)) == 0] {
                set q +%= 8;
                continue;
            };
        };
        mut c: i64 = 0;
        @unsafe {
            set c = deref[bitcast[q, rawptr], u8] as i64;
        };
        if[c == CH_LF] {
            break;
        };
        if[c < 128] {
            set q +%= 1;
        } else {
            set q +%= lex_check_bidi[q, se, "comment"];
        };
    };
    return q;
}

export func lex_block_comment[p: i64, se: i64] return[i64] {
    mut depth: i64 = 1;
    mut q: i64     = p +% 2;
    limit[q < se && depth > 0] {
        expr d = byte_of[q];
        if[d == CH_SLASH && q +% 1 < se && byte_of[q +% 1] == CH_STAR] {
            set depth += 1;
            set q +%= 2;
        } elif[d == CH_STAR && q +% 1 < se && byte_of[q +% 1] == CH_SLASH] {
            set depth -= 1;
            set q +%= 2;
        } elif[d < 128] {
            set q +%= 1;
        } else {
            set q +%= lex_check_bidi[q, se, "comment"];
        };
    };
    if[depth > 0] {
        lex_error_at["L003", "Unterminated block comment", p];
    };
    return q;
}
