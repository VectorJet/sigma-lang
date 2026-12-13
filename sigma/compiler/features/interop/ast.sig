/*
 * features/interop/ast — the node layouts of interop.
 *
 * Maintained by hand from the layouts written beside each kind in
 * core/syntax.sig. A node is a record of NODE_SIZE bytes; a kind uses fields a-f (NA-NF in
 * core/defs.sig) for what the comment names. These accessors are the only code that
 * should know which field is which.
 */

use[cstr_at from rt];
use[node_c, node_set_a, node_set_c from node];

export func foreign_set_lang[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}

export func foreign_decls[n: i64] return[i64] {
    return node_c[n];
}

export func foreign_set_decls[n: i64, v: i64] {
    node_set_c[n, v];
}
