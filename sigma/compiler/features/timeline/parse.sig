// features/timeline/parse — `-> before[f]` / `-> after[f]` hook clauses on functions.

use[T_ATNAME, T_LBRACK, T_RBRACK from defs];
use[N_ATTR, N_IDENT from syntax];
use[byte_of, cstr_at, range_is from rt];
use[node_set_a, node_set_b, node_set_c from node];
use[as_tok, tok_txt from records];
use[
    advance,
    cur_tok,
    expect,
    expect_ident,
    fix_replace,
    node_text,
    parse_error,
    peek_kind,
    tok_quote,
    from sigma::compiler::infrastructure::parser::cursor
];

// @before / @after followed by [
export func at_hook_name[] return[i64] {
    expr t = cur_tok[];
    if[as_tok[t].kind == T_ATNAME && peek_kind[1] == T_LBRACK && (range_is[tok_txt[t], as_tok[t].len, "@before"] == 1 || range_is[tok_txt[t], as_tok[t].len, "@after"] == 1)] {
        return 1;
    };
    return 0;
}

// before[f] / after[f] (the current token is the word, with or without
// @): an N_ATTR naming the hook, c = the target (book 18.3)
export func parse_hook_clause[] return[i64] {
    expr t      = cur_tok[];
    mut wp: i64 = tok_txt[t];
    mut wn: i64 = as_tok[t].len;
    if[byte_of[wp] == '@' as i64] {
        set wp = wp +% 1;
        set wn = wn -% 1;
    };
    if[range_is[wp, wn, "before"] == 0 && range_is[wp, wn, "after"] == 0] {
        fix_replace[tok_quote[t], "'before' or 'after'"];
        parse_error["expected an execution hook, 'before[...]' or 'after[...]'"];
    };
    expr hk = advance[];
    expr hn = node_text[N_ATTR, hk];
    if[byte_of[tok_txt[hk]] == '@' as i64] {
        node_set_a[hn, cstr_at[tok_txt[hk] +% 1]];
        node_set_b[hn, cstr_at[as_tok[hk].len -% 1]];
    };
    expect[T_LBRACK, "'['"];
    expr ht = expect_ident["the function the hook runs around"];
    if[ht != 0] {
        node_set_c[hn, node_text[N_IDENT, ht]];
    };
    expect[T_RBRACK, "']'"];
    return hn;
}
