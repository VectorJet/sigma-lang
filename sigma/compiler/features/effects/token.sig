/*
 * features/effects/token — the keywords and node kinds of effects and defaults.
 *
 * The feature's keywords and node kinds are its section of core/syntax.sig; the
 * lexer learns the feature's words from effects_keywords[], which lex_init calls.
 */

use[KW_EFFECT, KW_PURE, KW_READONLY from syntax];
use[lex_kw_put from sigma::compiler::core::hooks];

// register this feature's keywords with the lexer
export func effects_keywords[] {
    lex_kw_put["pure", 4, KW_PURE];
    lex_kw_put["readonly", 8, KW_READONLY];
    lex_kw_put["effect", 6, KW_EFFECT];
}
