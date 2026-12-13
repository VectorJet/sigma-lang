/*
 * features/declarations/token — the keywords and node kinds of module-level declarations.
 *
 * The feature's keywords and node kinds are its section of core/syntax.sig; the
 * lexer learns the feature's words from declarations_keywords[], which lex_init calls.
 */

use[KW_CONST, KW_ERRSET, KW_EXPORT, KW_PRIVATE, KW_PUBLIC, KW_STORE, KW_TYPE from syntax];
use[lex_kw_put from sigma::compiler::core::hooks];

// register this feature's keywords with the lexer
export func declarations_keywords[] {
    lex_kw_put["store", 5, KW_STORE];
    lex_kw_put["const", 5, KW_CONST];
    lex_kw_put["type", 4, KW_TYPE];
    lex_kw_put["export", 6, KW_EXPORT];
    lex_kw_put["public", 6, KW_PUBLIC];
    lex_kw_put["private", 7, KW_PRIVATE];
    lex_kw_put["errset", 6, KW_ERRSET];
}
