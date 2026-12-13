// features/generics/parse — generic parameters (book ch. 13): explicit `[T]` lists
// and the implicit generics of a `meta` parameter.

use[NF from defs];
use[N_IDENT from syntax];
use[buf_cstr, buf_cstr_copy, buf_int, buf_len, buf_new, cstr_at, str_of from rt];
use[
    node_a,
    node_b,
    node_c,
    node_clone,
    node_kind,
    node_next,
    node_set_a,
    node_set_b,
    node_set_c,
    node_set_con,
    node_set_d,
    node_set_next,
    from node
];
use[list_append from sigma::compiler::infrastructure::parser::cursor];

// is a type node a bare meta-type name usable as a parameter category?
export func meta_param_name[tn: i64] return[i64] {
    if[tn == 0 || node_kind[tn] != N_IDENT] {
        return 0;
    };
    expr p = node_a[tn];
    expr n = node_b[tn];
    return match str_of[p, n] {
        "num" => 1,
        "word" => 1,
        "logical" => 1,
        "container" => 1,
        "mathematical" => 1,
        "aggregate" => 1,
        "structype" => 1,
        "optype" => 1,
        _ => 0,
    };
}

/*
 * a parameter typed by a meta-type (book 1.2 rule 2: "accept any value
 * belonging to one of num's subtypes") is a generic parameter bounded by
 * that meta-type: func f[x: num] is func f[__m0: num][x: __m0]. The names
 * repeat on every parse, so instances re-parsed from tokens line up.
 */
export func implicit_generics[fn: i64] {
    mut k: i64 = 0;
    mut p: i64 = node_c[fn];
    limit[p != 0] {
        expr tn = node_c[p];
        if[meta_param_name[tn] == 1] {
            expr nb = buf_new[16];
            buf_cstr[nb, "__m"];
            buf_int[nb, k];
            expr gname: cstr = cstr_at[buf_cstr_copy[nb]];
            expr g           = node_clone[p];
            node_set_a[g, gname];
            node_set_b[g, cstr_at[buf_len[nb]]];
            node_set_c[g, tn];
            node_set_d[g, 0];
            node_set_next[g, 0];
            node_set_con[g, 0];
            expr ref = node_clone[tn];
            node_set_a[ref, gname];
            node_set_b[ref, cstr_at[buf_len[nb]]];
            node_set_c[ref, 0];
            node_set_c[p, ref];
            list_append[fn +% NF, g];
            set k += 1;
        };
        set p = node_next[p];
    };
}
