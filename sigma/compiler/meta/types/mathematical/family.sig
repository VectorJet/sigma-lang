/*
 * meta/types/mathematical/family — vector, matrix and tensor (book 1.7, ch. 2).
 *
 * Zero-cost wrappers over array layout, a sub-family of container. ty_math builds
 * the wrapper type; ty_scalar and ty_flat_count read through every dimension.
 */

use[MF_MATH, TYPE_SIZE, TY_ARRAY from defs];
use[fe_alloc, fe_copy from rt];
use[as_ty from records];
use[ty_cons, ty_size from sigma::compiler::core::hooks];

mut G_maths: i64 = 0;

export func ty_math[kind: i64, layout: i64, name: i64] return[i64] {
    mut l: i64 = G_maths;
    limit[l != 0] {
        expr t = as_ty[l].a;
        if[as_ty[t].c == kind && as_ty[t].a == as_ty[layout].a && as_ty[t].b == as_ty[layout].b] {
            return t;
        };
        set l = as_ty[l].b;
    };
    expr t = fe_alloc[TYPE_SIZE];
    fe_copy[t, layout, TYPE_SIZE];
    set as_ty[t].c    = kind;
    set as_ty[t].name = name;
    set G_maths       = ty_cons[t, G_maths];
    return t;
}

export func ty_math_kind[t: i64] return[i64] {
    if[t != 0 && as_ty[t].kind == TY_ARRAY] {
        return as_ty[t].c;
    };
    return 0;
}

// the scalar element of an (array) type, through every dimension
export func ty_scalar[t: i64] return[i64] {
    mut x: i64 = t;
    limit[as_ty[x].kind == TY_ARRAY] {
        set x = as_ty[x].a;
    };
    return x;
}

export func ty_flat_count[t: i64] return[i64] {
    expr sc = ty_scalar[t];
    if[ty_size[sc] == 0] {
        return 0;
    };
    return ty_size[t] / ty_size[sc];
}

// a vector / matrix / tensor: an array carrying its mathematical kind in TC
export func mathematical_family_of[t: i64] return[i64] {
    expr tc = as_ty[t].c;
    if[as_ty[t].kind == TY_ARRAY && tc != 0 && tc != 4 && tc != 5] {
        // simd / mask (TC 4, 5) are machine vectors, not mathematical
        return MF_MATH;
    };
    return 0;
}
