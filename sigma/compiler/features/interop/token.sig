/*
 * features/interop/token — the keywords and node kinds of foreign blocks.
 *
 * The feature's keywords and node kinds are its section of core/syntax.sig; the
 * lexer learns the feature's words from interop_keywords[], which lex_init calls.
 */

use[KW_FOREIGN from syntax];
use[lex_kw_put from sigma::compiler::core::hooks];

// register this feature's keywords with the lexer
export func interop_keywords[] {
    lex_kw_put["foreign", 7, KW_FOREIGN];
}
