/*
 * features/controlflow/token — the keywords and node kinds of blocks and conditionals.
 *
 * The feature's keywords and node kinds are its section of core/syntax.sig; the
 * lexer learns the feature's words from controlflow_keywords[], which lex_init calls.
 */

use[KW_BREAK, KW_CONTINUE, KW_ELIF, KW_ELSE, KW_GUARD, KW_HALT, KW_IF, KW_RETURN from syntax];
use[lex_kw_put from sigma::compiler::core::hooks];

// register this feature's keywords with the lexer
export func controlflow_keywords[] {
    lex_kw_put["if", 2, KW_IF];
    lex_kw_put["elif", 4, KW_ELIF];
    lex_kw_put["else", 4, KW_ELSE];
    lex_kw_put["break", 5, KW_BREAK];
    lex_kw_put["continue", 8, KW_CONTINUE];
    lex_kw_put["guard", 5, KW_GUARD];
    lex_kw_put["return", 6, KW_RETURN];
    lex_kw_put["halt", 4, KW_HALT];
}
