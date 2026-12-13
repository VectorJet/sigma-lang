/*
 * features/closures/ast — the node layouts of closures.
 *
 * Maintained by hand from the layouts written beside each kind in
 * core/syntax.sig. A node is a record of NODE_SIZE bytes; a kind uses fields a-f (NA-NF in
 * core/defs.sig) for what the comment names. These accessors are the only code that
 * should know which field is which.
 */

use[cstr_at from rt];
use[node_a, node_b, node_c, node_d, node_set_a, node_set_b, node_set_c, node_set_d from node];

// N_CLOSURE: a captures, b params, c ret, d body
export func closure_captures[n: i64] return[i64] {
    return node_a[n];
}

export func closure_set_captures[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}

export func closure_params[n: i64] return[i64] {
    return node_b[n];
}

export func closure_set_params[n: i64, v: i64] {
    node_set_b[n, cstr_at[v]];
}

export func closure_ret[n: i64] return[i64] {
    return node_c[n];
}

export func closure_set_ret[n: i64, v: i64] {
    node_set_c[n, v];
}

export func closure_body[n: i64] return[i64] {
    return node_d[n];
}

export func closure_set_body[n: i64, v: i64] {
    node_set_d[n, v];
}
