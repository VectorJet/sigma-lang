/*
 * infrastructure/context/ask — questions one part of the toolchain asks
 * another, including a part that has not run yet.
 *
 *   ctx_ask[Q_*, a, b, c] -> the answer, or CTX_NO_ANSWER
 *
 * The question's hundreds digit names who answers (Q_* in core/defs.sig):
 *
 *   1xx lexer     2xx parser     3xx lowering (codegen)
 *   4xx backend (sigil)          5xx C compiler (sigcc)
 *   6xx linker (sigld), from the previous link of the output
 *
 * The answerer computes the answer from what it owns when asked: the lexer
 * asks the parser which tokens take a raw body before anything is parsed, the
 * type layer asks the backend for the pointer width before any sigIL exists,
 * and @ctx[] asks the codegen for a function's symbol while it is checked.
 * sigil and sigcc answer through `--ctx-query` (driver/driver: drv_ctx_query).
 * Nothing is kept: a question asked twice is answered twice.
 */

use[
    CTX_NO_ANSWER,
    Q_BACKEND_CSEL,
    Q_BACKEND_FPRS,
    Q_BACKEND_GPRS,
    Q_BACKEND_PTR_BYTES,
    Q_C_CHAR_SIGNED,
    Q_C_INT_BYTES,
    Q_C_LONG_BYTES,
    Q_C_PTR_BYTES,
    Q_LEX_KEYWORD,
    Q_LINK_IMAGE_BYTES,
    Q_LINK_REFERENCED,
    Q_LINK_SYMBOL_OFFSET,
    Q_LOWER_SYMBOL,
    Q_PARSE_RAW_BODY,
    from defs
];
use[lex_kw_find from sigma::compiler::core::hooks];
use[parse_raw_body from sigma::compiler::core::hooks];
use[func_sym from sigma::compiler::core::hooks];
use[drv_ctx_query_int, drv_ctx_query_link from sigma::compiler::core::hooks];

export func ctx_ask[q: i64, a: i64, b: i64, c: i64] return[i64] {
    expr who = q / 100;
    if[who == 1] {
        if[q == Q_LEX_KEYWORD] {
            return lex_kw_find[a, b];
        };
    } elif[who == 2] {
        if[q == Q_PARSE_RAW_BODY] {
            return parse_raw_body[a, b, c];
        };
    } elif[who == 3] {
        if[q == Q_LOWER_SYMBOL] {
            return func_sym[a, b];
        };
    } elif[who == 4] {
        if[q == Q_BACKEND_PTR_BYTES] {
            return drv_ctx_query_int[0, "ptr_bytes"];
        };
        if[q == Q_BACKEND_GPRS] {
            return drv_ctx_query_int[0, "gprs"];
        };
        if[q == Q_BACKEND_FPRS] {
            return drv_ctx_query_int[0, "fprs"];
        };
        if[q == Q_BACKEND_CSEL] {
            return drv_ctx_query_int[0, "csel"];
        };
    } elif[who == 5] {
        if[q == Q_C_INT_BYTES] {
            return drv_ctx_query_int[1, "c_int_bytes"];
        };
        if[q == Q_C_LONG_BYTES] {
            return drv_ctx_query_int[1, "c_long_bytes"];
        };
        if[q == Q_C_PTR_BYTES] {
            return drv_ctx_query_int[1, "c_ptr_bytes"];
        };
        if[q == Q_C_CHAR_SIGNED] {
            return drv_ctx_query_int[1, "c_char_signed"];
        };
    };
    if[who == 6] {
        if[q == Q_LINK_IMAGE_BYTES] {
            return drv_ctx_query_link["image_bytes", 0];
        };
        if[q == Q_LINK_SYMBOL_OFFSET] {
            return drv_ctx_query_link["symbol_offset", a];
        };
        if[q == Q_LINK_REFERENCED] {
            return drv_ctx_query_link["referenced", a];
        };
    };
    return CTX_NO_ANSWER;
}
