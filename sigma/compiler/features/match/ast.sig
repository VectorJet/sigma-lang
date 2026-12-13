/*
 * features/match/ast — the node layouts of match.
 *
 * Maintained by hand from the layouts written beside each kind in
 * core/syntax.sig. A node is a record of NODE_SIZE bytes; a kind uses fields a-f (NA-NF in
 * core/defs.sig) for what the comment names. These accessors are the only code that
 * should know which field is which.
 */

use[cstr_at from rt];
use[node_a, node_b, node_c, node_set_a, node_set_b, node_set_c from node];

// N_ARM: a pattern, b guard, c body
export func arm_pattern[n: i64] return[i64] {
    return node_a[n];
}

export func arm_set_pattern[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}

export func arm_guard[n: i64] return[i64] {
    return node_b[n];
}

export func arm_set_guard[n: i64, v: i64] {
    node_set_b[n, cstr_at[v]];
}

export func arm_body[n: i64] return[i64] {
    return node_c[n];
}

export func arm_set_body[n: i64, v: i64] {
    node_set_c[n, v];
}

// N_MATCH: a scrutinee, b arms
export func match_scrutinee[n: i64] return[i64] {
    return node_a[n];
}

export func match_set_scrutinee[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}

export func match_arms[n: i64] return[i64] {
    return node_b[n];
}

export func match_set_arms[n: i64, v: i64] {
    node_set_b[n, cstr_at[v]];
}
