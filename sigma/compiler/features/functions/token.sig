/*
 * features/functions/token — the keywords and node kinds of functions, operators and op declarations.
 *
 * The feature's keywords and node kinds are its section of core/syntax.sig; the
 * lexer learns the feature's words from functions_keywords[], which lex_init calls.
 */

use[KW_FUNC, KW_OP from syntax];
use[lex_kw_put from sigma::compiler::core::hooks];

// register this feature's keywords with the lexer
export func functions_keywords[] {
    lex_kw_put["func", 4, KW_FUNC];
    lex_kw_put["op", 2, KW_OP];
}
