/*
 * features/ownership/token — the keywords and node kinds of ownership and unsafe.
 *
 * The feature's keywords and node kinds are its section of core/syntax.sig; the
 * lexer learns the feature's words from ownership_keywords[], which lex_init calls.
 */

use[KW_INOUT, KW_ISOLATED, KW_NOESCAPE, KW_OWN from syntax];
use[lex_kw_put from sigma::compiler::core::hooks];

// register this feature's keywords with the lexer
export func ownership_keywords[] {
    // @unsafe is lexed as an @name (lex_at_name); the bare word is a
    // name, and where it stands as the old keyword, P040
    lex_kw_put["noescape", 8, KW_NOESCAPE];
    lex_kw_put["inout", 5, KW_INOUT];
    lex_kw_put["own", 3, KW_OWN];
    lex_kw_put["isolated", 8, KW_ISOLATED];
}
