/*
 * features/loops/ast — the node layouts of loops.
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
    node_set_f,
    from node
];

// N_LIMIT: a init, b cond, c step, d body
export func limit_init[n: i64] return[i64] {
    return node_a[n];
}

export func limit_set_init[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}

export func limit_cond[n: i64] return[i64] {
    return node_b[n];
}

export func limit_set_cond[n: i64, v: i64] {
    node_set_b[n, cstr_at[v]];
}

export func limit_step[n: i64] return[i64] {
    return node_c[n];
}

export func limit_set_step[n: i64, v: i64] {
    node_set_c[n, v];
}

export func limit_body[n: i64] return[i64] {
    return node_d[n];
}

export func limit_set_body[n: i64, v: i64] {
    node_set_d[n, v];
}

// N_OVER: a/b name, c from, d to, e step, f body
export func over_name[n: i64] return[cstr] {
    return cstr_at[node_a[n]];
}

export func over_set_name[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}

export func over_name_len[n: i64] return[i64] {
    return node_b[n];
}

export func over_set_name_len[n: i64, v: i64] {
    node_set_b[n, cstr_at[v]];
}

export func over_from[n: i64] return[i64] {
    return node_c[n];
}

export func over_set_from[n: i64, v: i64] {
    node_set_c[n, v];
}

export func over_to[n: i64] return[i64] {
    return node_d[n];
}

export func over_set_to[n: i64, v: i64] {
    node_set_d[n, v];
}

export func over_step[n: i64] return[i64] {
    return node_e[n];
}

export func over_set_step[n: i64, v: i64] {
    node_set_e[n, v];
}

export func over_body[n: i64] return[i64] {
    return node_f[n];
}

export func over_set_body[n: i64, v: i64] {
    node_set_f[n, v];
}
