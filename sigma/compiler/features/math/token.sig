/*
 * features/math/token — the keywords and node kinds of math types.
 *
 * The feature's keywords and node kinds are its section of core/syntax.sig; the
 * lexer learns the feature's words from math_keywords[], which lex_init calls.
 */

use[KW_COMPLEX, KW_MATRIX, KW_TENSOR from syntax];
use[lex_kw_put from sigma::compiler::core::hooks];

// register this feature's keywords with the lexer
export func math_keywords[] {
    lex_kw_put["complex", 7, KW_COMPLEX];
    lex_kw_put["matrix", 6, KW_MATRIX];
    lex_kw_put["tensor", 6, KW_TENSOR];
}
