/*
 * features/comptime/token — the keywords and node kinds of compile-time evaluation.
 *
 * The feature's keywords and node kinds are its section of core/syntax.sig; the
 * lexer learns the feature's words from comptime_keywords[], which lex_init calls.
 */

// register this feature's keywords with the lexer
export func comptime_keywords[] {
    // @comptime is lexed as an @name (lex_at_name); the bare word is a
    // name, and where it stands as the old keyword, P038
}
