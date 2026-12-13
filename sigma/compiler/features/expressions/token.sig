/*
 * features/expressions/token — the keywords and node kinds of expressions and operators.
 *
 * The feature's keywords and node kinds are its section of core/syntax.sig; the
 * lexer learns the feature's words from expressions_keywords[], which lex_init calls.
 */

use[KW_ADDR, KW_AND, KW_AS, KW_DEREF, KW_FALSE, KW_INFTY, KW_NOR, KW_NOT, KW_OR, KW_TRUE, KW_XOR from syntax];
use[lex_kw_put from sigma::compiler::core::hooks];

// register this feature's keywords with the lexer
export func expressions_keywords[] {
    lex_kw_put["true", 4, KW_TRUE];
    lex_kw_put["false", 5, KW_FALSE];
    lex_kw_put["infty", 5, KW_INFTY];
    lex_kw_put["addr", 4, KW_ADDR];
    lex_kw_put["deref", 5, KW_DEREF];
    lex_kw_put["and", 3, KW_AND];
    lex_kw_put["or", 2, KW_OR];
    lex_kw_put["nor", 3, KW_NOR];
    lex_kw_put["xor", 3, KW_XOR];
    lex_kw_put["not", 3, KW_NOT];
    lex_kw_put["as", 2, KW_AS];
}
