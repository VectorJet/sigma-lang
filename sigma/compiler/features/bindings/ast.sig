/*
 * features/bindings/ast — the node layouts of bindings.
 *
 * Maintained by hand from the layouts written beside each kind in
 * core/syntax.sig. A node is a record of NODE_SIZE bytes; a kind uses fields a-f (NA-NF in
 * core/defs.sig) for what the comment names. These accessors are the only code that
 * should know which field is which.
 */

use[cstr_at from rt];
use[node_a, node_b, node_c, node_d, node_set_a, node_set_b, node_set_c, node_set_d from node];

// N_ASSIGN: b value, c operator
export func assign_value[n: i64] return[i64] {
    return node_b[n];
}

export func assign_operator[n: i64] return[i64] {
    return node_c[n];
}

// N_BIND: a/b name, c type, d init
export func bind_name[n: i64] return[i64] {
    return node_a[n];
}

export func bind_set_name[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}

export func bind_name_len[n: i64] return[i64] {
    return node_b[n];
}

export func bind_set_name_len[n: i64, v: i64] {
    node_set_b[n, cstr_at[v]];
}

export func bind_type[n: i64] return[i64] {
    return node_c[n];
}

export func bind_set_type[n: i64, v: i64] {
    node_set_c[n, v];
}

export func bind_init[n: i64] return[i64] {
    return node_d[n];
}

export func bind_set_init[n: i64, v: i64] {
    node_set_d[n, v];
}

// N_SET: a place, b value, c operator
export func set_place[n: i64] return[i64] {
    return node_a[n];
}

export func set_set_place[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}

export func set_value[n: i64] return[i64] {
    return node_b[n];
}

export func set_set_value[n: i64, v: i64] {
    node_set_b[n, cstr_at[v]];
}

export func set_operator[n: i64] return[i64] {
    return node_c[n];
}

export func set_set_operator[n: i64, v: i64] {
    node_set_c[n, v];
}
