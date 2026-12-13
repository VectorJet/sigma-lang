/*
 * features/expressions/ast — the node layouts of expressions.
 *
 * Maintained by hand from the layouts written beside each kind in
 * core/syntax.sig. A node is a record of NODE_SIZE bytes; a kind uses fields a-f (NA-NF in
 * core/defs.sig) for what the comment names. These accessors are the only code that
 * should know which field is which.
 */

use[cstr_at from rt];
use[node_a, node_b, node_c, node_d, node_set_a, node_set_b, node_set_c from node];

// N_ADDR: a operand
export func addr_operand[n: i64] return[i64] {
    return node_a[n];
}

// N_APPLY: a callee, b args
export func apply_callee[n: i64] return[i64] {
    return node_a[n];
}

export func apply_set_callee[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}

export func apply_args[n: i64] return[i64] {
    return node_b[n];
}

export func apply_set_args[n: i64, v: i64] {
    node_set_b[n, cstr_at[v]];
}

// N_ARRAYLIT: a elements
export func arraylit_elements[n: i64] return[i64] {
    return node_a[n];
}

// N_AS: a operand, b type
export func as_operand[n: i64] return[i64] {
    return node_a[n];
}

export func as_set_operand[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}

export func as_type[n: i64] return[i64] {
    return node_b[n];
}

export func as_set_type[n: i64, v: i64] {
    node_set_b[n, cstr_at[v]];
}

// N_FLOAT: a/b text
export func ast_float_text[n: i64] return[i64] {
    return node_a[n];
}

export func float_text_len[n: i64] return[i64] {
    return node_b[n];
}

// N_INT: a/b text
export func ast_int_text[n: i64] return[i64] {
    return node_a[n];
}

export func int_text_len[n: i64] return[i64] {
    return node_b[n];
}

// N_BINARY: a operator, b lhs, c rhs
export func binary_operator[n: i64] return[i64] {
    return node_a[n];
}

export func binary_set_operator[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}

export func binary_lhs[n: i64] return[i64] {
    return node_b[n];
}

export func binary_set_lhs[n: i64, v: i64] {
    node_set_b[n, cstr_at[v]];
}

export func binary_rhs[n: i64] return[i64] {
    return node_c[n];
}

export func binary_set_rhs[n: i64, v: i64] {
    node_set_c[n, v];
}

// N_BYTE: a/b token
export func byte_token[n: i64] return[i64] {
    return node_a[n];
}

// N_DEREF: a operand, b width
export func deref_operand[n: i64] return[i64] {
    return node_a[n];
}

export func deref_width[n: i64] return[i64] {
    return node_b[n];
}

// N_EXPRSTMT: a expr
export func exprstmt_expr[n: i64] return[i64] {
    return node_a[n];
}

export func exprstmt_set_expr[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}

// N_IDENT: a/b name
export func ident_name[n: i64] return[i64] {
    return node_a[n];
}

export func ident_set_name[n: i64, v_text: cstr] {
    node_set_a[n, v_text];
}

export func ident_name_len[n: i64] return[i64] {
    return node_b[n];
}

export func ident_set_name_len[n: i64, v: i64] {
    node_set_b[n, cstr_at[v]];
}

// N_MEMBER: a object, b/c name
export func member_object[n: i64] return[i64] {
    return node_a[n];
}

export func member_set_object[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}

export func member_name[n: i64] return[i64] {
    return node_b[n];
}

export func member_set_name[n: i64, v: i64] {
    node_set_b[n, cstr_at[v]];
}

export func member_name_len[n: i64] return[i64] {
    return node_c[n];
}

export func member_set_name_len[n: i64, v: i64] {
    node_set_c[n, v];
}

// N_NAMEDARG: a/b name, c value, d operator
export func namedarg_name[n: i64] return[i64] {
    return node_a[n];
}

export func namedarg_name_len[n: i64] return[i64] {
    return node_b[n];
}

export func namedarg_value[n: i64] return[i64] {
    return node_c[n];
}

export func namedarg_operator[n: i64] return[i64] {
    return node_d[n];
}

// N_RANGE: a lo, b hi
export func range_lo[n: i64] return[i64] {
    return node_a[n];
}

export func range_set_lo[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}

export func range_hi[n: i64] return[i64] {
    return node_b[n];
}

export func range_set_hi[n: i64, v: i64] {
    node_set_b[n, cstr_at[v]];
}

// N_STR: a/b token
export func str_token[n: i64] return[i64] {
    return node_a[n];
}

export func str_token_len[n: i64] return[i64] {
    return node_b[n];
}

// N_TUPLE: a elements
export func tuple_elements[n: i64] return[i64] {
    return node_a[n];
}

// N_UNARY: a operator, b operand
export func unary_operator[n: i64] return[i64] {
    return node_a[n];
}

export func unary_set_operator[n: i64, v: i64] {
    node_set_a[n, cstr_at[v]];
}

export func unary_operand[n: i64] return[i64] {
    return node_b[n];
}

export func unary_set_operand[n: i64, v: i64] {
    node_set_b[n, cstr_at[v]];
}
