/*
 * features/errors/ast — the node layouts of errors.
 *
 * Maintained by hand from the layouts written beside each kind in
 * core/syntax.sig. A node is a record of NODE_SIZE bytes; a kind uses fields a-f (NA-NF in
 * core/defs.sig) for what the comment names. These accessors are the only code that
 * should know which field is which.
 */

use[cstr_at from rt];
use[node_a, node_b, node_c, node_set_a from node];

// N_CATCH: a operand, b binding, c handler
export func catch_operand[n: i64] return[i64] {
    return node_a[n];
}

export func catch_binding[n: i64] return[i64] {
    return node_b[n];
}

export func catch_handler[n: i64] return[i64] {
    return node_c[n];
}

// N_TRY: a operand
export func try_operand[n: i64] return[i64] {
    return node_a[n];
}

export func try_set_operand[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}
