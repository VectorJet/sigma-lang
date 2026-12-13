/*
 * zork/sigdecl/query — structured questions about a sigdecl model.
 *
 * Zork's reporters (and later the toolchain context) ask these instead of
 * matching text: is the binding mut, does the type own what it holds, what is
 * the element type, which effect level does the function declare. Each answer
 * is read from the record when asked; nothing is cached.
 */

use[
    SDF_EFFECT,
    SDF_ISOLATED,
    SDF_MUT,
    SDF_PURE,
    SDF_READONLY,
    SDF_UNSAFE,
    SDQ_MUT,
    SDQ_OWN,
    SDT_ARRAY,
    SDT_CLOSURE,
    SDT_FUNC,
    SDT_OPTION,
    SDT_PTR,
    SDT_QUAL,
    SDT_SLICE,
    SD_BINDING,
    SD_FIELD,
    SD_FUNC,
    SD_PARAM,
    from kinds
];
use[sd_a, sd_b, sd_c, sd_count, sd_flags, sd_kind from sigma::zork::sigdecl::model];

// the type under any qualifiers
export func sd_strip[t: i64] return[i64] {
    mut it: i64 = t;
    limit[it != 0 && sd_kind[it] == SDT_QUAL] {
        set it = sd_a[it];
    };
    return it;
}

// 1 when the qualifier q is on the outside of t (own mut slice: own and mut)
export func sd_has_qual[t: i64, q: i64] return[i64] {
    mut it: i64 = t;
    limit[it != 0 && sd_kind[it] == SDT_QUAL] {
        if[sd_c[it] == q] {
            return 1;
        };
        set it = sd_a[it];
    };
    return 0;
}

// 1 when the declaration can be changed after it is made: a mut binding, or
// a binding/parameter whose type is mut
export func sd_is_mut[r: i64] return[i64] {
    if[(sd_flags[r] & SDF_MUT) != 0] {
        return 1;
    };
    if[sd_kind[r] == SD_PARAM || sd_kind[r] == SD_BINDING || sd_kind[r] == SD_FIELD] {
        return sd_has_qual[sd_a[r], SDQ_MUT];
    };
    return 0;
}

// 1 when the declared value is owned (it must be released or moved on)
export func sd_owns[r: i64] return[i64] {
    return sd_has_qual[sd_a[r], SDQ_OWN];
}

// the element type of a slice, array or pointer, else 0
export func sd_elem[t: i64] return[i64] {
    expr s = sd_strip[t];
    if[s == 0] {
        return 0;
    };
    expr k = sd_kind[s];
    if[k == SDT_SLICE || k == SDT_ARRAY || k == SDT_PTR || k == SDT_OPTION] {
        return sd_a[s];
    };
    return 0;
}

// a function's parameter count, or -1 when r is not callable
export func sd_arity[r: i64] return[i64] {
    if[sd_kind[r] == SD_FUNC] {
        return sd_count[sd_b[r]];
    };
    expr s = sd_strip[sd_a[r]];
    if[s != 0 && (sd_kind[s] == SDT_FUNC || sd_kind[s] == SDT_CLOSURE)] {
        return sd_count[sd_b[s]];
    };
    return 0 -% 1;
}

// the effect level a function declares: 0 none written, 1 pure, 2 read-only,
// 3 isolated, 4 effect[...], 5 unsafe (book 18.11 orders them)
export func sd_effect_level[r: i64] return[i64] {
    expr f = sd_flags[r];
    if[(f & SDF_UNSAFE) != 0] { return 5; };
    if[(f & SDF_EFFECT) != 0] { return 4; };
    if[(f & SDF_ISOLATED) != 0] { return 3; };
    if[(f & SDF_READONLY) != 0] { return 2; };
    if[(f & SDF_PURE) != 0] { return 1; };
    return 0;
}
