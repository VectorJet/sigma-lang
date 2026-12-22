/*
 * features/effects/parse — effects and handlers (book 17.9.4, 17.9.5, 18.11).
 *
 *   effect net = [io];              a marker effect and what it includes
 *   effect config { op get[...]; }  an effect with operations
 *   effect[net, m::config] func f   a declared effect set (also on a function type)
 *   handle { } with { E.op[x] => { resume v; } }
 *   defaults[immutable, effects, capabilities];
 *
 * handle, with, resume and abort are contextual words: `handle` starts a
 * handler only before a block that `with {` follows, and `resume` is a word
 * only inside a handler's arm.
 */

use[
    F_ABORT,
    F_COMPTIME,
    F_EFFECT,
    F_FOREIGN,
    F_ISOLATED,
    F_MACRO,
    F_PATH,
    F_PURE,
    F_RAWBODY,
    F_READONLY,
    F_UNSAFE,
    T_COLON,
    T_COMMA,
    T_DCOLON,
    T_DOT,
    T_EOF,
    T_EQ,
    T_FATARROW,
    T_IDENT,
    T_LBRACE,
    T_LBRACK,
    T_RBRACE,
    T_RBRACK,
    T_SEMI,
    from defs
];
use[
    KW_EFFECT,
    KW_OP,
    N_ATTR,
    N_CONSTRAINT,
    N_DEFAULTS,
    N_FUNC,
    N_HANDLE,
    N_HARM,
    N_IDENT,
    N_MEMBER,
    N_OPDECL,
    N_PARAM,
    N_RESUME,
    N_STORE,
    W_ABORT,
    W_HANDLE,
    W_RESUME,
    W_WITH,
    from syntax
];
use[byte_at, cstr_at, fe_alloc, range_is from rt];
use[
    node_con_at,
    node_flags,
    node_kind,
    node_next,
    node_set_a,
    node_set_b,
    node_set_c,
    node_set_flags,
    node_set_pos,
    from node
];
use[as_tok, tok_txt from records];
use[zork_ref from sigma::zork::context];
use[tok_pos from sigma::compiler::infrastructure::lexer::scanner];
use[
    accept,
    advance,
    at_id,
    cur_kind,
    cur_tok,
    expect,
    expect_ident,
    gget_G_pos,
    inside,
    list_append,
    list_first,
    node_at,
    node_text,
    parse_error,
    peek_id,
    peek_kind,
    sync_stmt,
    tok_at,
    from sigma::compiler::infrastructure::parser::cursor
];
use[
    program_items,
    store_members,
    store_set_name,
    store_set_name_len,
    from sigma::compiler::features::declarations::ast
];
use[parse_store from sigma::compiler::core::hooks];
use[
    member_set_name,
    member_set_name_len,
    member_set_object,
    from sigma::compiler::features::expressions::ast
];
use[parse_block from sigma::compiler::features::controlflow::parse];
use[parse_expr from sigma::compiler::features::expressions::parse];
use[parse_type_atom from sigma::compiler::features::types::parse];
use[
    effect_set_includes,
    handle_set_arms,
    handle_set_body,
    harm_set_block,
    harm_set_op,
    harm_set_params,
    resume_set_value,
    from sigma::compiler::features::effects::ast
];
use[T_INT, T_STR from defs];
use[node_name_is from sigma::compiler::infrastructure::sema::report];
use[effect_entry_set_shape from sigma::compiler::features::effects::ast];

mut G_eff_clause: i64 = 0; // an effect[...] modifier waiting for its function
mut G_in_arm: i64     = 0; // inside a handler's arm: `resume` is a word there

/*
 * [a, m::b, ...]: effect names, each the type-path node of its name. A .sigi
 * writes an inferred set as [_: a, b] (book 18.12.1); that `_` is kept as the
 * list's first entry. After an effect with operations it writes their number,
 * doubled, plus 1 when one is an `abort op` ([_: m::config 5]): a module that
 * only passes the effect on needs no more of its declaration.
 */
export func effect_name_list[] return[i64] {
    expr head = fe_alloc[8];
    if[peek_kind[1] == T_COLON && cur_kind[] == T_IDENT && range_is[tok_txt[cur_tok[]], as_tok[cur_tok[]].len, "_"] == 1] {
        list_append[head, parse_type_atom[]];
        advance[];
    };
    limit[cur_kind[] == T_IDENT] {
        expr e = parse_type_atom[];
        if[cur_kind[] == T_INT && list_first[head] != 0 && node_kind[list_first[head]] == N_IDENT && node_name_is[list_first[head], "_"] == 1] {
            expr t = advance[];
            effect_entry_set_shape[e, small_number[tok_txt[t], as_tok[t].len]];
        };
        list_append[head, e];
        if[accept[T_COMMA] == 0] {
            break;
        };
    };
    return list_first[head];
}

func effect_names[] return[i64] {
    expect[T_LBRACK, "'[' and the effects"];
    expr names = effect_name_list[];
    if[cur_kind[] != T_RBRACK] {
        zork_ref["17.9.4"];
        parse_error["an effect set lists effect names: effect[io, net] or effect[m::config]"];
    };
    expect[T_RBRACK, "']' after the effects"];
    return names;
}

func small_number[p: i64, n: i64] return[i64] {
    mut v: i64 = 0;
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        set v = v *% 10 +% byte_at[p, i] -% '0' as i64;
    };
    return v;
}

// effect[...] before a function or a function type: the clause (N_ATTR)
export func parse_effect_clause[] return[i64] {
    expr t = advance[];
    expr n = node_at[N_ATTR, t];
    node_set_a[n, "effect"];
    node_set_b[n, cstr_at[6]];
    node_set_c[n, effect_names[]];
    return n;
}

// effect[...] as a modifier: kept until the function after it is parsed
export func effect_modifier[] return[i64] {
    if[G_eff_clause != 0] {
        zork_ref["17.9.4"];
        parse_error["a function has one effect[...]: list every effect in it"];
    };
    set G_eff_clause = parse_effect_clause[];
    return F_EFFECT;
}

// take the waiting clause (0: none); callers restore it around nested items
export func effect_take[] return[i64] {
    expr c           = G_eff_clause;
    set G_eff_clause = 0;
    return c;
}

export func effect_attach[c: i64, fn: i64] {
    if[c == 0] {
        return;
    };
    if[fn != 0 && (node_kind[fn] == N_FUNC || node_kind[fn] == N_OPDECL)] {
        list_append[node_con_at[fn], c];
        return;
    };
    zork_ref["17.9.4"];
    parse_error["effect[...] attaches to a function"];
}

// at `effect NAME = [...]` or `effect NAME { ... }`?
export func at_effect_decl[] return[i64] {
    return (cur_kind[] == KW_EFFECT && peek_kind[1] == T_IDENT) as i64;
}

// an effect declaration, exported and imported like a store
export func parse_effect_decl[] return[i64] {
    if[peek_kind[2] != T_EQ] {
        // the ops are an interface's: parse_store reads the braces
        expr n = parse_store[];
        @unsafe {
            set deref[bitcast[n, rawptr], i64] = N_CONSTRAINT;
        };
        node_set_flags[n, node_flags[n] | F_EFFECT];
        return n;
    };
    expr n = node_at[N_CONSTRAINT, advance[]];
    node_set_flags[n, F_EFFECT];
    expr nm = advance[];
    store_set_name[n, tok_txt[nm]];
    store_set_name_len[n, as_tok[nm].len];
    node_set_pos[n, tok_pos[nm]];
    advance[];
    effect_set_includes[n, effect_names[]];
    expect[T_SEMI, "';' after the effect"];
    return n;
}

// `abort op`: at the word, before parse_func
export func at_abort_op[] return[i64] {
    return (at_id[W_ABORT] == 1 && peek_kind[1] == KW_OP) as i64;
}

export func abort_modifier[] return[i64] {
    advance[];
    return F_ABORT;
}

// at `handle { ... } with {`? The words are names everywhere else
// (`match handle { ... }`), so the block's end decides
export func at_handle[] return[i64] {
    if[at_id[W_HANDLE] == 0 || peek_kind[1] != T_LBRACE] {
        return 0;
    };
    mut i: i64     = gget_G_pos[] +% 1;
    mut depth: i64 = 0;
    limit {
        expr k = as_tok[tok_at[i]].kind;
        if[k == T_EOF] {
            return 0;
        };
        if[k == T_LBRACE] {
            set depth += 1;
        } elif[k == T_RBRACE] {
            set depth -= 1;
            if[depth == 0] {
                break;
            };
        };
        set i +%= 1;
    };
    expr at = gget_G_pos[];
    return (peek_id[i +% 1 -% at, W_WITH] == 1 && peek_kind[i +% 2 -% at] == T_LBRACE) as i64;
}

// handle { body } with { E.op[x, y] => { ... }, ... }
export func parse_handle[] return[i64] {
    expr n = node_at[N_HANDLE, advance[]];
    handle_set_body[n, parse_block[]];
    advance[];
    expect[T_LBRACE, "'{' and the handler's arms"];
    expr head = fe_alloc[8];
    limit[inside[T_RBRACE] == 1] {
        expr before = gget_G_pos[];
        list_append[head, parse_harm[]];
        if[accept[T_COMMA] == 0 && inside[T_RBRACE] == 1] {
            parse_error["expected ',' between handler arms"];
        };
        if[gget_G_pos[] == before] {
            advance[];
        };
    };
    expect[T_RBRACE, "'}' to close the handler"];
    handle_set_arms[n, list_first[head]];
    return n;
}

// E.op or m::E.op, up to the '[' of the arm's parameters
func effect_op_path[] return[i64] {
    expr first = expect_ident["an operation, EFFECT.op"];
    if[first == 0] {
        return 0;
    };
    mut n: i64 = node_text[N_IDENT, first];
    limit[(cur_kind[] == T_DOT || cur_kind[] == T_DCOLON) && peek_kind[1] == T_IDENT] {
        expr sep = advance[];
        expr m   = advance[];
        expr mm  = node_at[N_MEMBER, m];
        if[as_tok[sep].kind == T_DCOLON] {
            node_set_flags[mm, F_PATH];
        };
        member_set_object[mm, n];
        member_set_name[mm, tok_txt[m]];
        member_set_name_len[mm, as_tok[m].len];
        set n = mm;
    };
    return n;
}

func parse_harm[] return[i64] {
    expr n = node_at[N_HARM, cur_tok[]];
    // the path stops before '[': E.op or m::E.op
    harm_set_op[n, effect_op_path[]];
    expect[T_LBRACK, "'[' and the operation's parameter names"];
    expr head = fe_alloc[8];
    limit[inside[T_RBRACK] == 1] {
        expr nm = expect_ident["a parameter name"];
        if[nm == 0] {
            sync_stmt[];
            return n;
        };
        expr p = node_at[N_PARAM, nm];
        node_set_a[p, cstr_at[tok_txt[nm]]];
        node_set_b[p, cstr_at[as_tok[nm].len]];
        list_append[head, p];
        if[accept[T_COMMA] == 0] {
            break;
        };
    };
    expect[T_RBRACK, "']' after the parameter names"];
    harm_set_params[n, list_first[head]];
    expect[T_FATARROW, "'=>'"];
    expr save    = G_in_arm;
    set G_in_arm = 1;
    harm_set_block[n, parse_block[]];
    set G_in_arm = save;
    return n;
}

// (outside an arm only where a name could not stand, so that a misplaced
// resume is reported as one: S128)
export func at_resume[] return[i64] {
    if[at_id[W_RESUME] == 0] {
        return 0;
    };
    expr k = peek_kind[1];
    return (G_in_arm == 1 || k == T_SEMI || k == T_IDENT || k == T_INT || k == T_STR) as i64;
}

// resume v; / resume;
export func parse_resume[] return[i64] {
    expr n = node_at[N_RESUME, advance[]];
    if[cur_kind[] != T_SEMI && cur_kind[] != T_RBRACE] {
        resume_set_value[n, parse_expr[0]];
    };
    if[expect[T_SEMI, "';' after resume"] == 0] {
        sync_stmt[];
    };
    return n;
}

// defaults[immutable, effects, capabilities]; (book 18.11)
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
        } elif[as_tok[w].kind == T_IDENT && range_is[tok_txt[w], as_tok[w].len, "capabilities"] == 1] {
            node_set_flags[n, node_flags[n] | 4];
        } else {
            zork_ref["18.11"];
            parse_error["defaults[...] takes immutable, effects and capabilities"];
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
