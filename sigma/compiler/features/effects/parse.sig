// features/effects/parse — `defaults` blocks and the effects a function declares.

use[
    F_COMPTIME,
    F_EFFECT,
    F_FOREIGN,
    F_ISOLATED,
    F_MACRO,
    F_PURE,
    F_RAWBODY,
    F_READONLY,
    F_UNSAFE,
    T_COMMA,
    T_IDENT,
    T_LBRACK,
    T_RBRACK,
    T_SEMI,
    from defs
];
use[N_DEFAULTS, N_FUNC, N_OPDECL, N_STORE from syntax];
use[range_is from rt];
use[node_flags, node_kind, node_next, node_set_flags from node];
use[as_tok, tok_txt from records];
use[zork_ref from sigma::zork::context];
use[
    accept,
    advance,
    cur_tok,
    expect,
    inside,
    node_at,
    parse_error,
    from sigma::compiler::infrastructure::parser::cursor
];
use[program_items, store_members from sigma::compiler::features::declarations::ast];

// defaults[immutable, effects]; (book 18.11)
export func parse_defaults[] return[i64] {
    expr kt = advance[];
    expr n  = node_at[N_DEFAULTS, kt];
    expect[T_LBRACK, "'['"];
    limit[inside[T_RBRACK] == 1] {
        expr w = cur_tok[];
        if[as_tok[w].kind == T_IDENT && range_is[tok_txt[w], as_tok[w].len, "immutable"] == 1] {
            node_set_flags[n, node_flags[n] | 1];
        } elif[as_tok[w].kind == T_IDENT && range_is[tok_txt[w], as_tok[w].len, "effects"] == 1] {
            node_set_flags[n, node_flags[n] | 2];
        } else {
            zork_ref["18.11"];
            parse_error["defaults[...] takes immutable and effects"];
        };
        advance[];
        if[accept[T_COMMA] == 0] {
            break;
        };
    };
    expect[T_RBRACK, "']'"];
    accept[T_SEMI];
    return n;
}

// a function with no effect level of its own
export func undeclared_effect[fn: i64] return[i64] {
    if[(node_flags[fn] & (F_PURE | F_READONLY | F_ISOLATED | F_UNSAFE | F_EFFECT | F_FOREIGN | F_RAWBODY | F_COMPTIME | F_MACRO)) != 0] {
        return 0;
    };
    return 1;
}

// defaults[effects]: undeclared functions and ops are pure. (immutable is
// already how bindings behave: expr is fixed, mut opts in.)
export func apply_defaults[prog: i64] {
    mut eff: i64 = 0;
    mut it: i64  = program_items[prog];
    limit[it != 0] {
        if[node_kind[it] == N_DEFAULTS && (node_flags[it] & 2) != 0] {
            set eff = 1;
        };
        set it = node_next[it];
    };
    if[eff == 0] {
        return;
    };
    set it = program_items[prog];
    limit[it != 0] {
        if[node_kind[it] == N_FUNC && undeclared_effect[it] == 1] {
            node_set_flags[it, node_flags[it] | F_PURE];
        };
        if[node_kind[it] == N_STORE] {
            mut m: i64 = store_members[it];
            limit[m != 0] {
                if[(node_kind[m] == N_OPDECL || node_kind[m] == N_FUNC) && undeclared_effect[m] == 1] {
                    node_set_flags[m, node_flags[m] | F_PURE];
                };
                set m = node_next[m];
            };
        };
        set it = node_next[it];
    };
}
