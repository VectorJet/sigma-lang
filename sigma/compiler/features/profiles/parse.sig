/*
 * features/profiles/parse — resource profiles (book 17.9.3).
 *
 *   @profile[no_alloc, no_panic] func isr[] { ... }
 *   @profile[constant_time, public[n]] func ct_eq[a: slice[u8], b: slice[u8], n: i64] ...
 *   profile gba_isr = [no_alloc, no_panic, bounded_stack];
 *
 * @profile[...] is an N_ATTR named "profile" on the function's clause list
 * (like a hook clause), c = its entries: N_IDENT words, `public` with d =
 * the parameter names. A named profile is an N_CONST flagged F_PROFILE_DECL
 * whose init is the same entry list; sema (features/profiles/check) turns
 * both into PROF_* bits.
 */

use[F_PROFILE_DECL, T_ATNAME, T_COMMA, T_EQ, T_IDENT, T_INT, T_LBRACK, T_RBRACK, T_SEMI from defs];
use[KW_PUBLIC, N_ATTR, N_CONST, N_FUNC, N_IDENT, N_OPDECL from syntax];
use[cstr_at, fe_alloc, range_is from rt];
use[
    node_con_at,
    node_flags,
    node_kind,
    node_set_a,
    node_set_b,
    node_set_c,
    node_set_d,
    node_set_flags,
    node_set_pos,
    from node
];
use[as_tok, tok_txt from records];
use[tok_pos from sigma::compiler::infrastructure::lexer::scanner];
use[zork_ref from sigma::zork::context];
use[const_set_init, const_set_name, const_set_name_len from sigma::compiler::features::declarations::ast];
use[
    accept,
    advance,
    cur_kind,
    cur_tok,
    expect,
    expect_ident,
    ident_list,
    list_append,
    list_first,
    node_at,
    node_text,
    parse_error,
    peek_kind,
    sync_stmt,
    from sigma::compiler::infrastructure::parser::cursor
];

// @profile followed by [
export func at_profile[] return[i64] {
    expr t = cur_tok[];
    if[as_tok[t].kind == T_ATNAME && peek_kind[1] == T_LBRACK && range_is[tok_txt[t], as_tok[t].len, "@profile"] == 1] {
        return 1;
    };
    return 0;
}

// profile NAME = [...];
export func at_profile_decl[] return[i64] {
    expr t = cur_tok[];
    if[as_tok[t].kind == T_IDENT && peek_kind[1] == T_IDENT && peek_kind[2] == T_EQ && range_is[tok_txt[t], as_tok[t].len, "profile"] == 1] {
        return 1;
    };
    return 0;
}

// [entry, ...]: words, public[a, b], or (in an interface) the folded bits
func profile_entries[] return[i64] {
    expr head = fe_alloc[8];
    if[cur_kind[] == T_INT] {
        // a .sigi writes a named profile's folded value
        list_append[head, node_text[N_IDENT, advance[]]];
        return list_first[head];
    };
    expect[T_LBRACK, "'[' and the profile's entries"];
    limit[cur_kind[] == T_IDENT || cur_kind[] == KW_PUBLIC] {
        expr w = node_text[N_IDENT, advance[]];
        if[cur_kind[] == T_LBRACK] {
            // public[a, b]: constant_time parameters that are not secret
            advance[];
            node_set_d[w, ident_list[]];
            expect[T_RBRACK, "']' after the public parameters"];
        };
        list_append[head, w];
        if[accept[T_COMMA] == 0] {
            break;
        };
    };
    if[cur_kind[] != T_RBRACK] {
        zork_ref["17.9.3"];
        parse_error["a profile entry is a name: no_alloc, no_panic, no_recursion, bounded_stack, constant_time, public[params] or a named profile"];
    };
    expect[T_RBRACK, "']'"];
    return list_first[head];
}

// @profile[...]: the N_ATTR clause (the current token is @profile)
export func parse_profile_clause[] return[i64] {
    expr t = advance[];
    expr n = node_text[N_ATTR, t];
    node_set_a[n, cstr_at[tok_txt[t] +% 1]];
    node_set_b[n, cstr_at[as_tok[t].len -% 1]];
    node_set_c[n, profile_entries[]];
    return n;
}

// attach clause c to the function fn parsed after it
export func profile_attach[c: i64, fn: i64] {
    if[fn != 0 && (node_kind[fn] == N_FUNC || node_kind[fn] == N_OPDECL)] {
        list_append[node_con_at[fn], c];
        return;
    };
    zork_ref["17.9.3"];
    parse_error["@profile[...] attaches to a function"];
}

// profile NAME = [entries];
export func parse_profile_decl[] return[i64] {
    expr kt = advance[];
    expr n  = node_at[N_CONST, kt];
    node_set_flags[n, node_flags[n] | F_PROFILE_DECL];
    expr nm = expect_ident["a profile name"];
    if[nm == 0] {
        sync_stmt[];
        return n;
    };
    const_set_name[n, tok_txt[nm]];
    const_set_name_len[n, as_tok[nm].len];
    node_set_pos[n, tok_pos[nm]];
    expect[T_EQ, "'=' and the profile's entries"];
    const_set_init[n, profile_entries[]];
    accept[T_SEMI];
    return n;
}
