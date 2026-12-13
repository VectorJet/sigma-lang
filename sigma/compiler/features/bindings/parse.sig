// features/bindings/parse — `[mut] expr name[: T] = v;` (book ch. 6).

use[tok_pos from sigma::compiler::infrastructure::lexer::scanner];
use[F_MUT, T_COLON, T_EQ, T_SEMI from defs];
use[KW_EXPR, KW_MUT, N_BIND from syntax];
use[node_set_flags, node_set_pos from node];
use[as_tok, tok_txt from records];
use[zork_edit, zork_reason, zork_ref from sigma::zork::context];
use[
    accept,
    advance,
    cur_kind,
    cur_tok,
    expect,
    expect_ident,
    node_at,
    parse_error,
    sync_stmt,
    from sigma::compiler::infrastructure::parser::cursor
];
use[parse_type from sigma::compiler::features::types::parse];
use[parse_expr from sigma::compiler::features::expressions::parse];
use[bind_set_init, bind_set_name, bind_set_name_len, bind_set_type from sigma::compiler::features::bindings::ast];

// `mut name` (the old spelling): mut alone declares a mutable binding.
// Report it with the word removed, then parse on (book 8.1.1).
export func bind_mut_expr[t0: i64] {
    expr pos = tok_pos[t0];
    zork_reason["mut-expr"];
    zork_edit[pos, tok_pos[cur_tok[]] +% 5, "mut ", 0];
    zork_ref["8.1.1"];
    parse_error["'mut expr' is now 'mut': drop 'expr'"];
    advance[];
}

// expr name[: T] [= value];  /  mut name[: T] [= value];
export func parse_bind[] return[i64] {
    expr t0    = cur_tok[];
    mut f: i64 = 0;
    if[accept[KW_MUT] == 1] {
        set f = F_MUT;
    };
    if[f == F_MUT && cur_kind[] == KW_EXPR] {
        bind_mut_expr[t0];
    } elif[f == 0 && expect[KW_EXPR, "'expr'"] == 0] {
        sync_stmt[];
        return 0;
    };
    expr n = node_at[N_BIND, t0];
    node_set_flags[n, f];
    expr nm = expect_ident["a binding name"];
    if[nm == 0] {
        sync_stmt[];
        return n;
    };
    bind_set_name[n, tok_txt[nm]];
    bind_set_name_len[n, as_tok[nm].len];
    node_set_pos[n, tok_pos[nm]];
    if[accept[T_COLON] == 1] {
        bind_set_type[n, parse_type[1]];
    };
    if[accept[T_EQ] == 1] {
        bind_set_init[n, parse_expr[0]];
    };
    if[expect[T_SEMI, "';' after the binding"] == 0] {
        sync_stmt[];
    };
    return n;
}
