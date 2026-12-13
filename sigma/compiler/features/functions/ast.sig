/*
 * features/functions/ast — the node layouts of functions.
 *
 * Maintained by hand from the layouts written beside each kind in
 * core/syntax.sig. A node is a record of NODE_SIZE bytes; a kind uses fields a-f (NA-NF in
 * core/defs.sig) for what the comment names. These accessors are the only code that
 * should know which field is which.
 */

use[cstr_at from rt];
use[
    node_a,
    node_b,
    node_c,
    node_d,
    node_e,
    node_f,
    node_set_a,
    node_set_b,
    node_set_c,
    node_set_d,
    node_set_e,
    from node
];

// N_FUNC: a/b name, c params, d ret, e body, f generics
export func func_name[n: i64] return[i64] {
    return node_a[n];
}

export func func_set_name[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}

export func func_name_len[n: i64] return[i64] {
    return node_b[n];
}

export func func_set_name_len[n: i64, v: i64] {
    node_set_b[n, cstr_at[v]];
}

export func func_params[n: i64] return[i64] {
    return node_c[n];
}

export func func_set_params[n: i64, v: i64] {
    node_set_c[n, v];
}

export func func_ret[n: i64] return[i64] {
    return node_d[n];
}

export func func_set_ret[n: i64, v: i64] {
    node_set_d[n, v];
}

export func func_body[n: i64] return[i64] {
    return node_e[n];
}

export func func_set_body[n: i64, v: i64] {
    node_set_e[n, v];
}

export func func_generics[n: i64] return[i64] {
    return node_f[n];
}

// N_PARAM: a/b name, c type, d mode
export func param_name[n: i64] return[cstr] {
    return cstr_at[node_a[n]];
}

export func param_set_name[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}

export func param_name_len[n: i64] return[i64] {
    return node_b[n];
}

export func param_set_name_len[n: i64, v: i64] {
    node_set_b[n, cstr_at[v]];
}

export func param_type[n: i64] return[i64] {
    return node_c[n];
}

export func param_set_type[n: i64, v: i64] {
    node_set_c[n, v];
}

export func param_set_mode[n: i64, v: i64] {
    node_set_d[n, v];
}
