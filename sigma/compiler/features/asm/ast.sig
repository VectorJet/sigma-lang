/*
 * features/asm/ast — the node layouts of asm.
 *
 * Maintained by hand from the layouts written beside each kind in
 * core/syntax.sig. A node is a record of NODE_SIZE bytes; a kind uses fields a-f (NA-NF in
 * core/defs.sig) for what the comment names. These accessors are the only code that
 * should know which field is which.
 */

use[cstr_at from rt];
use[node_a, node_b, node_c, node_set_a, node_set_b, node_set_c from node];

// N_ATNAME: a/b name
export func atname_name[n: i64] return[i64] {
    return node_a[n];
}

export func atname_name_len[n: i64] return[i64] {
    return node_b[n];
}

// N_RAWBLOCK: a asmsigil, b/c raw
export func rawblock_asmsigil[n: i64] return[i64] {
    return node_a[n];
}

export func rawblock_set_asmsigil[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}

export func rawblock_raw[n: i64] return[i64] {
    return node_b[n];
}

export func rawblock_set_raw[n: i64, v: i64] {
    node_set_b[n, cstr_at[v]];
}

export func rawblock_raw_len[n: i64] return[i64] {
    return node_c[n];
}

export func rawblock_set_raw_len[n: i64, v: i64] {
    node_set_c[n, v];
}
