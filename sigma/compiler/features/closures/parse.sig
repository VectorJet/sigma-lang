// features/closures/parse — closure literals (book 5.13).

use[T_LBRACE, T_LBRACK, T_RBRACK from defs];
use[KW_RETURN, N_CLOSURE from syntax];
use[
    accept,
    advance,
    cur_kind,
    expect,
    node_at,
    peek_kind,
    from sigma::compiler::infrastructure::parser::cursor
];
use[parse_type from sigma::compiler::features::types::parse];
use[parse_args from sigma::compiler::features::expressions::parse];
use[parse_block from sigma::compiler::features::controlflow::parse];
use[parse_params from sigma::compiler::core::hooks];
use[
    closure_set_body,
    closure_set_captures,
    closure_set_params,
    closure_set_ret,
    from sigma::compiler::features::closures::ast
];

// closure[captures][params] return[R] { body }
export func parse_closure[] return[i64] {
    expr t = advance[];
    expr n = node_at[N_CLOSURE, t];
    if[accept[T_LBRACK] == 1] {
        closure_set_captures[n, parse_args[T_RBRACK]];
    };
    if[cur_kind[] == T_LBRACK] {
        closure_set_params[n, parse_params[]];
    };
    if[cur_kind[] == KW_RETURN && peek_kind[1] == T_LBRACK] {
        advance[];
        advance[];
        closure_set_ret[n, parse_type[1]];
        expect[T_RBRACK, "']'"];
    };
    if[cur_kind[] == T_LBRACE] {
        closure_set_body[n, parse_block[]];
    };
    return n;
}
