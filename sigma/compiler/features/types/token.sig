/*
 * features/types/token — the keywords and node kinds of type names.
 *
 * The feature's keywords and node kinds are its section of core/syntax.sig; the
 * lexer learns the feature's words from types_keywords[], which lex_init calls.
 */

use[KW_NULL, KW_VOID from syntax];
use[lex_kw_put from sigma::compiler::core::hooks];

// register this feature's keywords with the lexer
export func types_keywords[] {
    lex_kw_put["null", 4, KW_NULL];
    lex_kw_put["void", 4, KW_VOID];
}
