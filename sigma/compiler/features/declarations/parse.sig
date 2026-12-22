/*
 * features/declarations/parse — parsing of module-level declarations (book ch. 5, 7, 23).
 *
 *   const NAME: T = v;        type Name = T;
 *   store S { f: T; ... }     and the members of a store (fields, constants, ops)
 *
 * Produces N_CONST, N_TYPEDEF and N_STORE nodes. The parser dispatches
 * here on the leading keyword; cursor and node helpers are the shared parser services.
 */

use[abort_modifier, at_abort_op, effect_attach, effect_take from sigma::compiler::features::effects::parse];
use[at_profile, parse_profile_clause, profile_attach from sigma::compiler::features::profiles::parse];
use[tok_pos from sigma::compiler::infrastructure::lexer::scanner];
use[
    F_C_ENUM,
    F_INTERNAL,
    F_MUT,
    F_PACKED,
    F_PRIVATE,
    F_UNION,
    PH_PARSE,
    T_COLON,
    T_COMMA,
    T_EQ,
    T_HASH,
    T_IDENT,
    T_LBRACE,
    T_LBRACK,
    T_RBRACE,
    T_RBRACK,
    T_SEMI,
    from defs
];
use[
    KW_CONST,
    KW_FUNC,
    KW_MUT,
    KW_OP,
    KW_UNION,
    N_CONST,
    N_FIELD,
    N_FUNC,
    N_OPDECL,
    N_STORE,
    N_TYPEDEF,
    W_PACKED,
    from syntax
];
use[fe_alloc from rt];
use[
    node_e,
    node_flags,
    node_set_c,
    node_set_d,
    node_set_e,
    node_set_f,
    node_set_flags,
    node_set_pos,
    node_set_toki,
    node_set_tokn,
    node_set_toks,
    from node
];
use[as_tok, tok_txt from records];
use[gget_G_attr_flags, gset_G_attr_flags, parse_modifiers from sigma::compiler::infrastructure::parser::program];
use[
    accept,
    advance,
    at_id,
    cur_kind,
    expect,
    expect_ident,
    expect_type_name,
    gget_G_ntoks,
    gget_G_pos,
    gget_G_toks,
    inside,
    list_append,
    list_first,
    node_at,
    node_text,
    parse_error,
    peek_kind,
    skip_balanced,
    sync_stmt,
    from sigma::compiler::infrastructure::parser::cursor
];
use[
    attach_contracts,
    is_contract_word,
    parse_contract,
    store_invariants,
    from sigma::compiler::features::contracts::parse
];
use[parse_type from sigma::compiler::features::types::parse];
use[parse_expr from sigma::compiler::features::expressions::parse];
use[parse_func, parse_params from sigma::compiler::features::functions::parse];
use[parse_enum_variant from sigma::compiler::features::enums::parse];
use[ctx_depth, ctx_enter, ctx_leave, ctx_rename_token from sigma::compiler::infrastructure::context::scope];
use[
    const_set_init,
    const_set_name,
    const_set_name_len,
    const_set_type,
    store_constraint,
    store_set_constraint,
    store_set_members,
    store_set_name,
    store_set_name_len,
    typedef_set_name,
    typedef_set_name_len,
    typedef_set_type,
    from sigma::compiler::features::declarations::ast
];

// store[constraint]? Name { members }
// parse_store: the construct is on the parser context stack while it is parsed
export func parse_store[] return[i64] {
    expr pd = ctx_enter[PH_PARSE, "a store"];
    expr r  = parse_store_in[];
    ctx_leave[pd];
    return r;
}

func parse_store_in[] return[i64] {
    expr k0 = gget_G_pos[];
    expr kt = advance[];
    expr n  = node_at[N_STORE, kt];
    node_set_toks[n, gget_G_toks[]];
    node_set_toki[n, k0];
    node_set_tokn[n, gget_G_ntoks[]];
    // #[packed] before the store is consumed here: attribute handling for
    // the store's members runs while its body is parsed
    if[(gget_G_attr_flags[] & F_PACKED) != 0] {
        node_set_flags[n, node_flags[n] | F_PACKED];
        gset_G_attr_flags[gget_G_attr_flags[] ^^ F_PACKED];
    };
    if[(gget_G_attr_flags[] & F_C_ENUM) != 0] {
        node_set_flags[n, node_flags[n] | F_C_ENUM];
        gset_G_attr_flags[gget_G_attr_flags[] ^^ F_C_ENUM];
    };
    if[accept[T_LBRACK] == 1] {
        limit[inside[T_RBRACK] == 1] {
            if[at_id[W_PACKED] == 1] {
                // packed is a layout modifier, not the store's constraint
                advance[];
                node_set_flags[n, node_flags[n] | F_PACKED];
            } elif[cur_kind[] == KW_UNION] {
                // store[union]: untagged fields at one offset (book 26.4.3)
                advance[];
                node_set_flags[n, node_flags[n] | F_UNION];
            } elif[store_constraint[n] == 0] {
                store_set_constraint[n, parse_type[0]];
            } elif[node_e[n] == 0] {
                // store[enum, i32]: an enum's declared backing width
                node_set_e[n, parse_type[0]];
            } else {
                // further constraint words (book 14.1)
                parse_type[0];
            };
            if[accept[T_COMMA] == 0] {
                break;
            };
        };
        expect[T_RBRACK, "']'"];
    };
    expr nm = expect_type_name["a store name"];
    if[nm == 0] {
        sync_stmt[];
        return n;
    };
    ctx_rename_token[ctx_depth[] - 1, "the store", nm];
    store_set_name[n, tok_txt[nm]];
    store_set_name_len[n, as_tok[nm].len];
    node_set_pos[n, tok_pos[nm]];
    if[cur_kind[] == T_LBRACK] {
        // store box[T]: generic parameters
        node_set_f[n, parse_params[]];
    };
    if[expect[T_LBRACE, "'{'"] == 0] {
        sync_stmt[];
        return n;
    };
    expr head     = fe_alloc[8];
    expr mpending = fe_alloc[8];
    limit[inside[T_RBRACE] == 1] {
        expr before = gget_G_pos[];
        expr m      = parse_member[];
        attach_contracts[mpending, m];
        list_append[head, m];
        if[gget_G_pos[] == before] {
            parse_error["expected a field, variant, or op"];
            advance[];
        };
    };
    expect[T_RBRACE, "'}' to close the store"];
    accept[T_SEMI];
    store_set_members[n, list_first[head]];
    store_invariants[n];
    return n;
}

export func parse_member[] return[i64] {
    if[at_profile[] == 1] {
        // @profile[...] op name[...] (book 17.9.3)
        expr pc = parse_profile_clause[];
        expr pm = parse_member[];
        profile_attach[pc, pm];
        return pm;
    };
    mut flags: i64 = parse_modifiers[];
    expr eff       = effect_take[];
    if[at_abort_op[] == 1] {
        // abort op name[...]: its handler may leave (book 17.9.5)
        set flags = flags | abort_modifier[];
    };
    expr k     = cur_kind[];
    mut n: i64 = 0;
    if[k == KW_OP] {
        set n = parse_func[N_OPDECL];
    } elif[k == KW_FUNC] {
        set n = parse_func[N_FUNC];
    } elif[k == KW_CONST] {
        set n = parse_const[];
    } elif[k == T_HASH] {
        advance[];
        skip_balanced[];
        return 0;
    } elif[is_contract_word[] == 1] {
        set n = parse_contract[];
    } elif[k == KW_MUT || (k == T_IDENT && peek_kind[1] == T_COLON)] {
        mut mf: i64 = 0;
        if[accept[KW_MUT] == 1] {
            set mf = F_MUT;
        };
        expr nm = expect_ident["a field name"];
        if[nm == 0] {
            sync_stmt[];
            return 0;
        };
        set n = node_text[N_FIELD, nm];
        // private / internal on a field restricts it to its module / package (book 18.7)
        node_set_flags[n, mf | (flags & (F_PRIVATE | F_INTERNAL))];
        expect[T_COLON, "':' and the field type"];
        node_set_c[n, parse_type[1]];
        if[accept[T_EQ] == 1] {
            node_set_d[n, parse_expr[0]];
        };
        expect[T_SEMI, "';' after the field"];
    } elif[k == T_IDENT] {
        set n = parse_enum_variant[];
    } else {
        parse_error["expected a field, variant, or op"];
        sync_stmt[];
        return 0;
    };
    effect_attach[eff, n];
    if[n != 0] {
        node_set_flags[n, node_flags[n] | flags];
    };
    return n;
}

// const name[: T] = value;
export func parse_const[] return[i64] {
    expr kt = advance[];
    expr n  = node_at[N_CONST, kt];
    expr nm = expect_ident["a constant name"];
    if[nm == 0] {
        sync_stmt[];
        return n;
    };
    const_set_name[n, tok_txt[nm]];
    const_set_name_len[n, as_tok[nm].len];
    node_set_pos[n, tok_pos[nm]];
    if[accept[T_COLON] == 1] {
        const_set_type[n, parse_type[1]];
    };
    if[expect[T_EQ, "'=' and the value"] == 1] {
        const_set_init[n, parse_expr[0]];
    };
    if[expect[T_SEMI, "';' after the constant"] == 0] {
        sync_stmt[];
    };
    return n;
}

// type Name = T;
export func parse_typedef[] return[i64] {
    expr kt = advance[];
    expr n  = node_at[N_TYPEDEF, kt];
    expr nm = expect_type_name["a type name"];
    if[nm == 0] {
        sync_stmt[];
        return n;
    };
    typedef_set_name[n, tok_txt[nm]];
    typedef_set_name_len[n, as_tok[nm].len];
    if[cur_kind[] == T_LBRACK] {
        node_set_f[n, parse_params[]];
    };
    if[expect[T_EQ, "'='"] == 1] {
        typedef_set_type[n, parse_type[1]];
    };
    if[expect[T_SEMI, "';'"] == 0] {
        sync_stmt[];
    };
    return n;
}
