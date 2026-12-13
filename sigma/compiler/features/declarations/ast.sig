/*
 * features/declarations/ast — the node layouts of declarations.
 *
 * Maintained by hand from the layouts written beside each kind in
 * core/syntax.sig. A node is a record of NODE_SIZE bytes; a kind uses fields a-f (NA-NF in
 * core/defs.sig) for what the comment names. These accessors are the only code that
 * should know which field is which.
 */

use[cstr_at from rt];
use[node_a, node_b, node_c, node_d, node_e, node_set_a, node_set_b, node_set_c, node_set_d, node_set_e from node];

// N_BASE: a param, b value, c block
export func base_param[n: i64] return[i64] {
    return node_a[n];
}

export func base_value[n: i64] return[i64] {
    return node_b[n];
}

export func base_block[n: i64] return[i64] {
    return node_c[n];
}

// N_CONST: a/b name, c type, d init
export func const_name[n: i64] return[i64] {
    return node_a[n];
}

export func const_set_name[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}

export func const_name_len[n: i64] return[i64] {
    return node_b[n];
}

export func const_set_name_len[n: i64, v: i64] {
    node_set_b[n, cstr_at[v]];
}

export func const_type[n: i64] return[i64] {
    return node_c[n];
}

export func const_set_type[n: i64, v: i64] {
    node_set_c[n, v];
}

export func const_init[n: i64] return[i64] {
    return node_d[n];
}

export func const_set_init[n: i64, v: i64] {
    node_set_d[n, v];
}

// N_ERRSET: a/b name, c variants
export func errset_name[n: i64] return[i64] {
    return node_a[n];
}

export func errset_set_name[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}

export func errset_name_len[n: i64] return[i64] {
    return node_b[n];
}

export func errset_set_name_len[n: i64, v: i64] {
    node_set_b[n, cstr_at[v]];
}

export func errset_set_variants[n: i64, v: i64] {
    node_set_c[n, v];
}

// N_FIELD: a/b name, c type, d default
export func field_name[n: i64] return[i64] {
    return node_a[n];
}

export func field_name_len[n: i64] return[i64] {
    return node_b[n];
}

export func field_type[n: i64] return[i64] {
    return node_c[n];
}

export func field_default[n: i64] return[i64] {
    return node_d[n];
}

export func opaque_body[n: i64] return[i64] {
    return node_c[n];
}

export func opaque_set_body[n: i64, v: i64] {
    node_set_c[n, v];
}

export func opaque_set_count[n: i64, v: i64] {
    node_set_d[n, v];
}

// N_PROGRAM: a items
export func program_items[n: i64] return[i64] {
    return node_a[n];
}

export func program_set_items[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}

// N_PROGRAM e: the block-scoped uses (book 18.5.7), cells [node, next]
export func program_local_uses[n: i64] return[i64] {
    return node_e[n];
}

export func program_set_local_uses[n: i64, v: i64] {
    node_set_e[n, v];
}

// N_STORE: a/b name, c members, d constraint
export func store_name[n: i64] return[i64] {
    return node_a[n];
}

export func store_set_name[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}

export func store_name_len[n: i64] return[i64] {
    return node_b[n];
}

export func store_set_name_len[n: i64, v: i64] {
    node_set_b[n, cstr_at[v]];
}

export func store_members[n: i64] return[i64] {
    return node_c[n];
}

export func store_set_members[n: i64, v: i64] {
    node_set_c[n, v];
}

export func store_constraint[n: i64] return[i64] {
    return node_d[n];
}

export func store_set_constraint[n: i64, v: i64] {
    node_set_d[n, v];
}

// N_TYPEDEF: a/b name, c type
export func typedef_name[n: i64] return[i64] {
    return node_a[n];
}

export func typedef_set_name[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}

export func typedef_name_len[n: i64] return[i64] {
    return node_b[n];
}

export func typedef_set_name_len[n: i64, v: i64] {
    node_set_b[n, cstr_at[v]];
}

export func typedef_type[n: i64] return[i64] {
    return node_c[n];
}

export func typedef_set_type[n: i64, v: i64] {
    node_set_c[n, v];
}

// N_VARIANT: a/b name, c payload
export func variant_name[n: i64] return[i64] {
    return node_a[n];
}

export func variant_name_len[n: i64] return[i64] {
    return node_b[n];
}

export func variant_payload[n: i64] return[i64] {
    return node_c[n];
}
