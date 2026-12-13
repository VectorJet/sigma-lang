/*
 * meta/types/family — the registry of meta-type families (book 1.1, 1.2).
 *
 * A family is a TY_META type whose TA is an MF_* constant. This module names them,
 * builds the one TY_META type of each family, finds a family by its source name,
 * orders them (a sub-family lies within its parent) and answers the two questions
 * the rest of the compiler asks: which family does a concrete type belong to
 * (meta_family_of, the step of the typeof ladder) and is a type a member of a
 * meta-type (meta_member, book 1.2 rule 1). Each family's own rules live in its
 * directory under meta/types/.
 */

use[
    MF_AGGREGATE,
    MF_ARRAY,
    MF_CALLABLE,
    MF_CLOSURE,
    MF_CONTAINER,
    MF_COUNT,
    MF_FUNC,
    MF_LOGICAL,
    MF_MATH,
    MF_META,
    MF_NUM,
    MF_OPTYPE,
    MF_PTR,
    MF_STRUCTYPE,
    MF_UNION,
    MF_VARIABLE,
    MF_WORD,
    TYPE_SIZE,
    TY_ERROR,
    TY_META,
    from defs
];
use[cstr_addr, fe_alloc, fe_perm_begin, fe_perm_end, range_is from rt];
use[as_ty from records];
use[meta_self_family from sigma::compiler::meta::types::meta::family];
use[num_family_of from sigma::compiler::meta::types::num::family];
use[word_family_of from sigma::compiler::meta::types::word::family];
use[logical_family_of from sigma::compiler::meta::types::logical::family];
use[mathematical_family_of from sigma::compiler::meta::types::mathematical::family];
use[array_family_of from sigma::compiler::meta::types::array::family];
use[container_admits from sigma::compiler::meta::types::container::family];
use[aggregate_family_of from sigma::compiler::meta::types::aggregate::family];
use[callable_family_of from sigma::compiler::meta::types::callable::family];
use[ptr_family_of from sigma::compiler::meta::types::ptr::family];
use[union_family_of from sigma::compiler::meta::types::union::family];

mut G_metas: i64 = 0;

export func meta_name[f: i64] return[i64] {
    if[f == MF_NUM] { return cstr_addr["num"]; };
    if[f == MF_WORD] { return cstr_addr["word"]; };
    if[f == MF_LOGICAL] { return cstr_addr["logical"]; };
    if[f == MF_ARRAY] { return cstr_addr["array"]; };
    if[f == MF_CONTAINER] { return cstr_addr["container"]; };
    if[f == MF_MATH] { return cstr_addr["mathematical"]; };
    if[f == MF_AGGREGATE] { return cstr_addr["aggregate"]; };
    if[f == MF_STRUCTYPE] { return cstr_addr["structype"]; };
    if[f == MF_OPTYPE] { return cstr_addr["optype"]; };
    if[f == MF_CALLABLE] { return cstr_addr["callable"]; };
    if[f == MF_FUNC] { return cstr_addr["func"]; };
    if[f == MF_CLOSURE] { return cstr_addr["closure"]; };
    if[f == MF_PTR] { return cstr_addr["ptr"]; };
    if[f == MF_UNION] { return cstr_addr["union"]; };
    if[f == MF_VARIABLE] { return cstr_addr["variable"]; };
    return cstr_addr["meta"];
}

// the one TY_META type of family f; a meta-type has no size and is never a value
export func ty_meta[f: i64] return[i64] {
    @unsafe {
        if[G_metas == 0] {
            fe_perm_begin[];
            set G_metas = fe_alloc[MF_COUNT *% 8];
            fe_perm_end[];
        };
        expr have = deref[bitcast[G_metas +% f *% 8, rawptr], i64];
        if[have != 0] {
            return have;
        };
        expr t                                             = fe_alloc[TYPE_SIZE];
        set deref[bitcast[t, rawptr], i64]                 = TY_META;
        set as_ty[t].a                                     = f;
        set as_ty[t].bytes                                 = 0;
        set as_ty[t].align                                 = 1;
        set as_ty[t].sigil                                 = cstr_addr["void"];
        set as_ty[t].name                                  = meta_name[f];
        set deref[bitcast[G_metas +% f *% 8, rawptr], i64] = t;
        return t;
    };
}

// the family named (p, n), or 0: num, word, logical, container,
// mathematical, aggregate, structype, optype, callable, variable, meta,
// and the bare constructor names array, ptr, union, func, closure
export func meta_family_named[p: i64, n: i64] return[i64] {
    if[range_is[p, n, "num"] == 1] { return MF_NUM; };
    if[range_is[p, n, "word"] == 1] { return MF_WORD; };
    if[range_is[p, n, "logical"] == 1] { return MF_LOGICAL; };
    if[range_is[p, n, "array"] == 1] { return MF_ARRAY; };
    if[range_is[p, n, "container"] == 1] { return MF_CONTAINER; };
    if[range_is[p, n, "mathematical"] == 1] { return MF_MATH; };
    if[range_is[p, n, "aggregate"] == 1] { return MF_AGGREGATE; };
    if[range_is[p, n, "storetypes"] == 1] { return MF_AGGREGATE; };
    if[range_is[p, n, "structype"] == 1] { return MF_STRUCTYPE; };
    if[range_is[p, n, "optype"] == 1] { return MF_OPTYPE; };
    if[range_is[p, n, "callable"] == 1] { return MF_CALLABLE; };
    if[range_is[p, n, "func"] == 1] { return MF_FUNC; };
    if[range_is[p, n, "closure"] == 1] { return MF_CLOSURE; };
    if[range_is[p, n, "ptr"] == 1] { return MF_PTR; };
    if[range_is[p, n, "union"] == 1] { return MF_UNION; };
    if[range_is[p, n, "variable"] == 1] { return MF_VARIABLE; };
    if[range_is[p, n, "meta"] == 1] { return MF_META; };
    return 0;
}

/*
 * the family a family is a sub-family of, or 0: the whole hierarchy of
 * book 1.7 / 1.8 is this table, so a new sub-family is one line
 *   aggregate -> structype, optype      container -> mathematical
 *   callable  -> func, closure
 */
export func meta_parent[f: i64] return[i64] {
    if[f == MF_STRUCTYPE || f == MF_OPTYPE] { return MF_AGGREGATE; };
    if[f == MF_MATH] { return MF_CONTAINER; };
    if[f == MF_FUNC || f == MF_CLOSURE] { return MF_CALLABLE; };
    return 0;
}

/*
 * the family of a concrete type (the typeof ladder, book 1.2.1): the most
 * specific family it belongs to, or 0 for the absolute primitives and the top
 * and bottom types. The families are disjoint for concrete types, so the order
 * only decides the two overlaps: complex is a store but numeric, and a
 * vector / matrix / tensor is an array but mathematical.
 */
export func meta_family_of[t: i64] return[i64] {
    mut f: i64 = meta_self_family[t];
    if[f != 0] { return f; };
    set f = num_family_of[t];
    if[f != 0] { return f; };
    set f = word_family_of[t];
    if[f != 0] { return f; };
    set f = logical_family_of[t];
    if[f != 0] { return f; };
    set f = mathematical_family_of[t];
    if[f != 0] { return f; };
    set f = array_family_of[t];
    if[f != 0] { return f; };
    set f = aggregate_family_of[t];
    if[f != 0] { return f; };
    set f = callable_family_of[t];
    if[f != 0] { return f; };
    set f = ptr_family_of[t];
    if[f != 0] { return f; };
    return union_family_of[t];
}

// is family a contained in family b (a sub-family, at any depth, or the same)?
export func meta_within[a: i64, b: i64] return[i64] {
    mut f: i64 = a;
    limit[f != 0] {
        if[f == b] {
            return 1;
        };
        set f = meta_parent[f];
    };
    return 0;
}

// is concrete type t a member of meta-type m (book 1.2 rule 1)? A family may
// admit more than the types that classify into it (container admits every
// array), so the families that do say so; the rest are decided by ancestry.
export func meta_member[t: i64, m: i64] return[i64] {
    expr f = as_ty[m].a;
    if[as_ty[t].kind == TY_ERROR] {
        return 1;
    };
    if[as_ty[t].kind == TY_META] {
        if[f == MF_META] {
            return 1;
        };
        return meta_within[as_ty[t].a, f];
    };
    if[f == MF_CONTAINER] {
        return container_admits[t];
    };
    expr tf = meta_family_of[t];
    if[tf == 0] {
        return 0;
    };
    return meta_within[tf, f];
}
