/*
 * features/match/token — the keywords and node kinds of match and patterns.
 *
 * The feature's keywords and node kinds are its section of core/syntax.sig; the
 * lexer learns the feature's words from match_keywords[], which lex_init calls.
 */

use[KW_MATCH from syntax];
use[lex_kw_put from sigma::compiler::core::hooks];

// register this feature's keywords with the lexer
export func match_keywords[] {
    lex_kw_put["match", 5, KW_MATCH];
}
