/*
 * features/bindings/token — the keywords and node kinds of bindings and assignment.
 *
 * The feature's keywords and node kinds are its section of core/syntax.sig; the
 * lexer learns the feature's words from bindings_keywords[], which lex_init calls.
 */

use[KW_EXPR, KW_MUT, KW_SET from syntax];
use[lex_kw_put from sigma::compiler::core::hooks];

// register this feature's keywords with the lexer
export func bindings_keywords[] {
    lex_kw_put["expr", 4, KW_EXPR];
    lex_kw_put["mut", 3, KW_MUT];
    lex_kw_put["set", 3, KW_SET];
}
