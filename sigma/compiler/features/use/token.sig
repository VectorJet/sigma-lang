/*
 * features/use/token — the keywords and node kinds of use declarations and `mode[...]`.
 *
 * The feature's keywords and node kinds are its section of core/syntax.sig; the
 * lexer learns the feature's words from use_keywords[], which lex_init calls.
 */

use[KW_USE from syntax];
use[lex_kw_put from sigma::compiler::core::hooks];

// register this feature's keywords with the lexer
export func use_keywords[] {
    lex_kw_put["use", 3, KW_USE];
}
