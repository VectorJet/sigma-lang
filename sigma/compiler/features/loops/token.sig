/*
 * features/loops/token — the keywords and node kinds of loops.
 *
 * The feature's keywords and node kinds are its section of core/syntax.sig; the
 * lexer learns the feature's words from loops_keywords[], which lex_init calls.
 */

use[KW_LIMIT, KW_OVER from syntax];
use[lex_kw_put from sigma::compiler::core::hooks];

// register this feature's keywords with the lexer
export func loops_keywords[] {
    lex_kw_put["limit", 5, KW_LIMIT];
    lex_kw_put["over", 4, KW_OVER];
}
