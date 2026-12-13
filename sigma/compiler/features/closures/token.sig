/*
 * features/closures/token — the keywords and node kinds of closures.
 *
 * The feature's keywords and node kinds are its section of core/syntax.sig; the
 * lexer learns the feature's words from closures_keywords[], which lex_init calls.
 */

use[KW_CLOSURE from syntax];
use[lex_kw_put from sigma::compiler::core::hooks];

// register this feature's keywords with the lexer
export func closures_keywords[] {
    lex_kw_put["closure", 7, KW_CLOSURE];
}
