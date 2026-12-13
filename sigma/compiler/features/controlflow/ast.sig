/*
 * features/controlflow/ast — the node layouts of controlflow.
 *
 * Maintained by hand from the layouts written beside each kind in
 * core/syntax.sig. A node is a record of NODE_SIZE bytes; a kind uses fields a-f (NA-NF in
 * core/defs.sig) for what the comment names. These accessors are the only code that
 * should know which field is which.
 */

use[cstr_at from rt];
use[node_a, node_b, node_c, node_set_a, node_set_b, node_set_c from node];

// N_BLOCK: a statements
export func block_statements[n: i64] return[i64] {
    return node_a[n];
}

export func block_set_statements[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}

// N_BLOCKEXPR: a block
export func blockexpr_block[n: i64] return[i64] {
    return node_a[n];
}

// N_IF: a cond, b then, c else
export func if_cond[n: i64] return[i64] {
    return node_a[n];
}

export func if_set_cond[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}

export func if_then[n: i64] return[i64] {
    return node_b[n];
}

export func if_set_then[n: i64, v: i64] {
    node_set_b[n, cstr_at[v]];
}

export func if_else[n: i64] return[i64] {
    return node_c[n];
}

export func if_set_else[n: i64, v: i64] {
    node_set_c[n, v];
}

// N_GUARD: a condition, b failure block
export func guard_condition[n: i64] return[i64] {
    return node_a[n];
}

export func guard_set_condition[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}

export func guard_failure[n: i64] return[i64] {
    return node_b[n];
}

export func guard_set_failure[n: i64, v: i64] {
    node_set_b[n, cstr_at[v]];
}

// N_RETURN: a value
export func return_value[n: i64] return[i64] {
    return node_a[n];
}

export func return_set_value[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}
