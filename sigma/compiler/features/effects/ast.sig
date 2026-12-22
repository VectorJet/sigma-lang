/*
 * features/effects/ast — the nodes of effects and handlers (book 17.9.4, 17.9.5).
 *
 *   effect declaration   N_CONSTRAINT flagged F_EFFECT: an interface's shape
 *                        (its ops are the table's slots), so the name, the
 *                        exports and the imports are a store's. A marker
 *                        `effect net = [io];` has no members and keeps the
 *                        effects it includes in d.
 *   effect[a, m::b]      N_ATTR "effect" on a function's clause list, or on a
 *                        function type's node_con: c the entries
 *   an entry             the type-path node of its name (N_IDENT, or N_MEMBER
 *                        flagged F_PATH for m::b)
 *   handle { } with { }  N_HANDLE: a body block, b arms
 *   E.op[x, y] => { }    N_HARM: a the op's path, b parameters (N_PARAM), c block;
 *                        once checked d its closure, e the N_OPDECL, f the
 *                        type of the whole handle expression
 *   resume v;            N_RESUME: a the value, or 0
 */

use[F_EFFECT from defs];
use[N_ATTR, N_CONSTRAINT from syntax];
use[cstr_at, range_is from rt];
use[
    node_a,
    node_b,
    node_c,
    node_con,
    node_d,
    node_e,
    node_f,
    node_flags,
    node_kind,
    node_next,
    node_set_a,
    node_set_b,
    node_set_c,
    node_set_d,
    node_set_e,
    node_set_f,
    from node
];

// is n an effect declaration?
export func effect_is_decl[n: i64] return[bool] {
    return n != 0 && node_kind[n] == N_CONSTRAINT && (node_flags[n] & F_EFFECT) != 0;
}

// the effects a marker includes (`effect net = [io];`), an entry list
export func effect_includes[n: i64] return[i64] {
    return node_d[n];
}

export func effect_set_includes[n: i64, l: i64] {
    node_set_d[n, l];
}

// a function's effect[...] clause, or 0 when its set is inferred
export func effect_clause[fn: i64] return[i64] {
    if[(node_flags[fn] & F_EFFECT) == 0] {
        return 0;
    };
    mut c: i64 = node_con[fn];
    limit[c != 0] {
        if[node_kind[c] == N_ATTR && range_is[node_a[c], node_b[c], "effect"] == 1] {
            return c;
        };
        set c = node_next[c];
    };
    return 0;
}

export func effect_entries[clause: i64] return[i64] {
    return node_c[clause];
}

// an entry of an interface's inferred set: what follows its path (sets.sig,
// effect_shape), 0 for an effect without operations
export func effect_entry_shape[e: i64] return[i64] {
    return node_d[e];
}

export func effect_entry_set_shape[e: i64, v: i64] {
    node_set_d[e, v];
}

export func handle_body[n: i64] return[i64] {
    return node_a[n];
}

export func handle_set_body[n: i64, b: i64] {
    node_set_a[n, cstr_at[b]];
}

export func handle_arms[n: i64] return[i64] {
    return node_b[n];
}

export func handle_set_arms[n: i64, l: i64] {
    node_set_b[n, cstr_at[l]];
}

export func harm_op[n: i64] return[i64] {
    return node_a[n];
}

export func harm_set_op[n: i64, p: i64] {
    node_set_a[n, cstr_at[p]];
}

export func harm_params[n: i64] return[i64] {
    return node_b[n];
}

export func harm_set_params[n: i64, l: i64] {
    node_set_b[n, cstr_at[l]];
}

export func harm_block[n: i64] return[i64] {
    return node_c[n];
}

export func harm_set_block[n: i64, b: i64] {
    node_set_c[n, b];
}

export func resume_value[n: i64] return[i64] {
    return node_a[n];
}

export func resume_set_value[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}

export func harm_closure[n: i64] return[i64] {
    return node_d[n];
}

export func harm_set_closure[n: i64, c: i64] {
    node_set_d[n, c];
}

export func harm_decl[n: i64] return[i64] {
    return node_e[n];
}

export func harm_set_decl[n: i64, d: i64] {
    node_set_e[n, d];
}

export func harm_result[n: i64] return[i64] {
    return node_f[n];
}

export func harm_set_result[n: i64, t: i64] {
    node_set_f[n, t];
}
