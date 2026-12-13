/*
 * features/unions/token — the keywords and node kinds of unions.
 *
 * The feature's keywords and node kinds are its section of core/syntax.sig; the
 * lexer learns the feature's words from unions_keywords[], which lex_init calls.
 */

use[KW_UNION from syntax];
use[lex_kw_put from sigma::compiler::core::hooks];

// register this feature's keywords with the lexer
export func unions_keywords[] {
    lex_kw_put["union", 5, KW_UNION];
}
