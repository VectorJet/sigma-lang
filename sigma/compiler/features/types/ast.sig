/*
 * features/types/ast — the node layouts of types.
 *
 * Maintained by hand from the layouts written beside each kind in
 * core/syntax.sig. A node is a record of NODE_SIZE bytes; a kind uses fields a-f (NA-NF in
 * core/defs.sig) for what the comment names. These accessors are the only code that
 * should know which field is which.
 */

use[cstr_at from rt];
use[node_a, node_b, node_set_a, node_set_b from node];

// N_TYPEFUNC: b ret
export func typefunc_ret[n: i64] return[i64] {
    return node_b[n];
}

export func typefunc_set_ret[n: i64, v: i64] {
    node_set_b[n, cstr_at[v]];
}

// N_TYPEUNION: a member
export func typeunion_member[n: i64] return[i64] {
    return node_a[n];
}

export func typeunion_set_member[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}
