// infrastructure/types/unions — union, tuple and result types: variants, niches,
// tag and payload layout, and inference sets.

use[TYPE_SIZE, TY_CSTR, TY_FUNC, TY_INT, TY_NULL, TY_PTR, TY_RAWPTR, TY_STR, TY_TUPLE, TY_UNION from defs];
use[buf_cstr, buf_cstr_copy, buf_int, buf_new, cstr_addr, cstr_at, fe_alloc, mem_eq from rt];
use[as_ty, as_variant from records];
use[
    assignable_plain,
    ty_align,
    ty_cons,
    ty_int,
    ty_list_eq,
    ty_name,
    ty_size,
    from sigma::compiler::infrastructure::types::database
];
use[var_new from sigma::compiler::infrastructure::types::scope];
use[enum_backing_type from sigma::compiler::core::hooks];

mut G_infer_sets: i64 = 0;
mut G_nunion: i64     = 0;
mut G_tuples: i64     = 0; // TY_LIST of interned tuples
mut G_unions: i64     = 0; // TY_LIST of every union type (gen defines them)

// an enum whose variants carry no payload (an errset)
export func is_tag_union[t: i64] return[i64] {
    mut v: i64 = as_ty[t].a;
    limit[v != 0] {
        if[as_variant[v].payload != 0] {
            return 0;
        };
        set v = as_variant[v].next;
    };
    return 1;
}

/*
 * the nullable union optimization (book 12.3): T | null with T a pointer
 * (ptr, rawptr, cstr, func, str) has no tag; null is the zero address.
 * For an unsigned integer T, null is 0 and a value v is stored as v + 1,
 * so T's maximum is not representable (S043). Returns T's variant, or 0
 * when the tagged layout applies (signed integers keep it for now).
 */
export func union_niche[t: i64] return[i64] {
    @unsafe {
        if[as_ty[t].kind != TY_UNION || as_ty[t].c != 0 || as_ty[t].b != 2] {
            return 0;
        };
        expr v0        = as_ty[t].a;
        expr v1        = as_variant[v0].next;
        mut pv: i64    = 0;
        mut nullv: i64 = 0;
        if[as_variant[v0].payload != 0 && as_ty[as_variant[v0].payload].kind == TY_NULL] {
            set nullv = v0;
            set pv    = v1;
        } elif[as_variant[v1].payload != 0 && as_ty[as_variant[v1].payload].kind == TY_NULL] {
            set nullv = v1;
            set pv    = v0;
        };
        if[nullv == 0 || as_variant[pv].payload == 0] {
            return 0;
        };
        expr k = deref[bitcast[as_variant[pv].payload, rawptr], i64];
        if[k == TY_PTR || k == TY_RAWPTR || k == TY_CSTR || k == TY_FUNC || k == TY_STR] {
            return pv;
        };
        if[k == TY_INT && as_ty[as_variant[pv].payload].b == 0 && as_ty[as_variant[pv].payload].a <= 64] {
            return pv;
        };
        return 0;
    };
}

// a niche union whose payload is an offset integer
export func union_int_niche[t: i64] return[i64] {
    expr nv = union_niche[t];
    if[nv != 0 && as_ty[as_variant[nv].payload].kind == TY_INT] {
        return nv;
    };
    return 0;
}

export func types_unions[] return[i64] {
    return G_unions;
}

// a fresh union record (variants added by union_add_variant); decl is the
// enum store / errset node, 1 for Result, 0 for an anonymous union
export func ty_union_new[decl: i64, name_text: cstr] return[i64] {
    expr name = cstr_addr[name_text];
    @unsafe {
        expr t                             = fe_alloc[TYPE_SIZE];
        set deref[bitcast[t, rawptr], i64] = TY_UNION;
        set as_ty[t].c                     = decl;
        set G_nunion += 1;
        expr b = buf_new[16];
        buf_cstr[b, "@U."];
        buf_int[b, G_nunion];
        set as_ty[t].sigil = buf_cstr_copy[b];
        set as_ty[t].name  = name;
        set G_unions       = ty_cons[t, G_unions];
        return t;
    };
}

export func union_add_variant[t: i64, name_text: cstr, nlen: i64, pay: i64] return[i64] {
    expr name = cstr_addr[name_text];
    expr v    = var_new[name, nlen, pay, as_ty[t].b];
    if[as_ty[t].a == 0] {
        set as_ty[t].a = v;
    } else {
        mut x: i64 = as_ty[t].a;
        limit[as_variant[x].next != 0] {
            set x = as_variant[x].next;
        };
        set as_variant[x].next = v;
    };
    set as_ty[t].b = as_ty[t].b +% 1;
    return v;
}

export func list_has[l: i64, t: i64] return[i64] {
    mut x: i64 = l;
    limit[x != 0] {
        if[as_ty[x].a == t] {
            return 1;
        };
        set x = as_ty[x].b;
    };
    return 0;
}

// append t to the list at hp unless present; returns 1 when added
export func list_add_unique[hp: i64, t: i64] return[i64] {
    @unsafe {
        if[list_has[deref[bitcast[hp, rawptr], i64], t] == 1] {
            return 0;
        };
        expr c = ty_cons[t, 0];
        if[deref[bitcast[hp, rawptr], i64] == 0] {
            set deref[bitcast[hp, rawptr], i64] = c;
            return 1;
        };
        mut x: i64 = deref[bitcast[hp, rawptr], i64];
        limit[as_ty[x].b != 0] {
            set x = as_ty[x].b;
        };
        set as_ty[x].b = c;
        return 1;
    };
}

export func union_members_eq[t: i64, l: i64] return[i64] {
    mut v: i64 = as_ty[t].a;
    mut x: i64 = l;
    limit[v != 0 && x != 0] {
        if[as_variant[v].payload != as_ty[x].a || as_variant[v].name != 0] {
            return 0;
        };
        set v = as_variant[v].next;
        set x = as_ty[x].b;
    };
    if[v == 0 && x == 0] {
        return 1;
    };
    return 0;
}

// anonymous union of a TY_LIST of types: nested anonymous unions flatten,
// repeats collapse, order is kept (book 3.2.7); one member is itself
export func ty_union_of[types: i64] return[i64] {
    @unsafe {
        expr head  = fe_alloc[8];
        mut n: i64 = 0;
        mut l: i64 = types;
        limit[l != 0] {
            expr m = as_ty[l].a;
            if[as_ty[m].kind == TY_UNION && as_ty[m].c == 0] {
                mut v: i64 = as_ty[m].a;
                limit[v != 0] {
                    set n += list_add_unique[head, as_variant[v].payload];
                    set v = as_variant[v].next;
                };
            } else {
                set n += list_add_unique[head, m];
            };
            set l = as_ty[l].b;
        };
        if[n == 1] {
            return as_ty[deref[bitcast[head, rawptr], i64]].a;
        };
        mut u: i64 = G_unions;
        limit[u != 0] {
            expr t = as_ty[u].a;
            if[as_ty[t].c == 0 && union_members_eq[t, deref[bitcast[head, rawptr], i64]] == 1] {
                return t;
            };
            set u = as_ty[u].b;
        };
        expr nb    = buf_new[64];
        mut x: i64 = deref[bitcast[head, rawptr], i64];
        limit[x != 0] {
            buf_cstr[nb, ty_name[as_ty[x].a]];
            set x = as_ty[x].b;
            if[x != 0] {
                buf_cstr[nb, " | "];
            };
        };
        expr t = ty_union_new[0, cstr_at[buf_cstr_copy[nb]]];
        set x  = deref[bitcast[head, rawptr], i64];
        limit[x != 0] {
            union_add_variant[t, cstr_at[0], 0, as_ty[x].a];
            set x = as_ty[x].b;
        };
        return t;
    };
}

// Result[T, E] / T!E: the Ok/Err union (book 23.4), interned by (T, E)
export func ty_result[okt: i64, errt: i64] return[i64] {
    mut u: i64 = G_unions;
    limit[u != 0] {
        expr t = as_ty[u].a;
        if[as_ty[t].c == 1] {
            expr v0 = as_ty[t].a;
            if[as_variant[v0].payload == okt && as_variant[as_variant[v0].next].payload == errt] {
                return t;
            };
        };
        set u = as_ty[u].b;
    };
    expr nb = buf_new[64];
    buf_cstr[nb, ty_name[okt]];
    buf_cstr[nb, "!"];
    buf_cstr[nb, ty_name[errt]];
    expr t = ty_union_new[1, cstr_at[buf_cstr_copy[nb]]];
    union_add_variant[t, "Ok", 2, okt];
    union_add_variant[t, "Err", 3, errt];
    return t;
}

export func ty_is_result[t: i64] return[i64] {
    if[as_ty[t].kind == TY_UNION && as_ty[t].c == 1] {
        return 1;
    };
    return 0;
}

// a tuple (multi-field variant payloads): interned by members
export func ty_tuple[l: i64] return[i64] {
    @unsafe {
        mut x: i64 = G_tuples;
        limit[x != 0] {
            expr t = as_ty[x].a;
            if[ty_list_eq[as_ty[t].a, l] == 1] {
                return t;
            };
            set x = as_ty[x].b;
        };
        expr t                             = fe_alloc[TYPE_SIZE];
        set deref[bitcast[t, rawptr], i64] = TY_TUPLE;
        set as_ty[t].a                     = l;
        expr b                             = buf_new[64];
        expr nb                            = buf_new[64];
        buf_cstr[b, "{ "];
        buf_cstr[nb, "tuple["];
        mut m: i64 = l;
        limit[m != 0] {
            buf_cstr[b, cstr_at[as_ty[as_ty[m].a].sigil]];
            buf_cstr[nb, ty_name[as_ty[m].a]];
            set m = as_ty[m].b;
            if[m != 0] {
                buf_cstr[b, ", "];
                buf_cstr[nb, ", "];
            };
        };
        buf_cstr[b, " }"];
        buf_cstr[nb, "]"];
        set as_ty[t].sigil = buf_cstr_copy[b];
        set as_ty[t].name  = buf_cstr_copy[nb];
        set G_tuples       = ty_cons[t, G_tuples];
        return t;
    };
}

// offset of member i of a tuple (C-like layout)
export func tuple_offset[t: i64, idx: i64] return[i64] {
    mut off: i64 = 0;
    mut i: i64   = 0;
    mut m: i64   = as_ty[t].a;
    limit[m != 0] {
        expr mt = as_ty[m].a;
        expr a  = ty_align[mt];
        set off = (off +% a -% 1) / a *% a;
        if[i == idx] {
            return off;
        };
        set off += ty_size[mt];
        set i += 1;
        set m = as_ty[m].b;
    };
    return off;
}

export func tuple_size[t: i64] return[i64] {
    mut off: i64 = 0;
    mut al: i64  = 1;
    mut m: i64   = as_ty[t].a;
    limit[m != 0] {
        expr mt = as_ty[m].a;
        expr a  = ty_align[mt];
        set off = (off +% a -% 1) / a *% a +% ty_size[mt];
        if[a > al] {
            set al = a;
        };
        set m = as_ty[m].b;
    };
    return (off +% al -% 1) / al *% al;
}

export func tuple_align[t: i64] return[i64] {
    mut al: i64 = 1;
    mut m: i64  = as_ty[t].a;
    limit[m != 0] {
        expr a = ty_align[as_ty[m].a];
        if[a > al] {
            set al = a;
        };
        set m = as_ty[m].b;
    };
    return al;
}

// the width of a union's tag: one byte, unless the store declared a wider
// backing type (an imported C enum, book 26.4.3)
export func union_tag_size[t: i64] return[i64] {
    if[as_ty[t].kind == TY_UNION && as_ty[t].tag > 0] {
        return as_ty[t].tag;
    };
    return 1;
}

// the tag as an integer type of that width (gen loads and stores it)
export func union_tag_type[t: i64] return[i64] {
    expr backing = enum_backing_type[t];
    if[backing != 0] {
        return backing;
    };
    return ty_int[8 *% union_tag_size[t], 0];
}

// where the payload begins: after the tag, aligned for the payload
export func union_payload_off[t: i64] return[i64] {
    mut off: i64 = union_payload_align[t];
    if[union_tag_size[t] > off] {
        set off = union_tag_size[t];
    };
    return off;
}

// union layout (book 12.2): a tag, the payload at the largest variant
// alignment, the size rounded to that alignment
export func union_payload_align[t: i64] return[i64] {
    mut a: i64 = 1;
    mut v: i64 = as_ty[t].a;
    limit[v != 0] {
        if[as_variant[v].payload != 0] {
            expr va = ty_align[as_variant[v].payload];
            if[va > a] {
                set a = va;
            };
        };
        set v = as_variant[v].next;
    };
    return a;
}

export func union_payload_size[t: i64] return[i64] {
    mut sz: i64 = 0;
    mut v: i64  = as_ty[t].a;
    limit[v != 0] {
        if[as_variant[v].payload != 0] {
            expr vs = ty_size[as_variant[v].payload];
            if[vs > sz] {
                set sz = vs;
            };
        };
        set v = as_variant[v].next;
    };
    return sz;
}

// the variant of t named (p, n), or 0
export func union_find_named[t: i64, p: i64, n: i64] return[i64] {
    mut v: i64 = as_ty[t].a;
    limit[v != 0] {
        if[as_variant[v].name != 0 && mem_eq[as_variant[v].name, as_variant[v].len, cstr_at[p], n] == 1] {
            return v;
        };
        set v = as_variant[v].next;
    };
    return 0;
}

// the anonymous variant of t whose payload accepts a value of type pt,
// preferring an exact match; 0 when none does
export func union_find_type[t: i64, pt: i64] return[i64] {
    mut v: i64 = as_ty[t].a;
    limit[v != 0] {
        if[as_variant[v].name == 0 && as_variant[v].payload == pt] {
            return v;
        };
        set v = as_variant[v].next;
    };
    set v = as_ty[t].a;
    limit[v != 0] {
        if[as_variant[v].name == 0 && as_variant[v].payload != 0 && assignable_plain[pt, as_variant[v].payload] == 1] {
            return v;
        };
        set v = as_variant[v].next;
    };
    return 0;
}

// union a's variants are all in b (book 12.6: widening to a superset)
export func union_subset[a: i64, b: i64] return[i64] {
    mut v: i64 = as_ty[a].a;
    limit[v != 0] {
        if[as_variant[v].name != 0] {
            if[union_find_named[b, as_variant[v].name, as_variant[v].len] == 0] {
                return 0;
            };
        } elif[union_find_type[b, as_variant[v].payload] == 0] {
            return 0;
        };
        set v = as_variant[v].next;
    };
    return 1;
}

export func ty_infer_set[] return[i64] {
    expr t           = ty_union_new[0, "_"];
    set G_infer_sets = ty_cons[t, G_infer_sets];
    return t;
}

export func is_infer_set[t: i64] return[i64] {
    mut l: i64 = G_infer_sets;
    limit[l != 0] {
        if[as_ty[l].a == t] {
            return 1;
        };
        set l = as_ty[l].b;
    };
    return 0;
}

// add an error type's variants to an inferred set (by name, deduplicated)
export func infer_set_add[iset: i64, e: i64] {
    if[as_ty[e].kind == TY_UNION] {
        mut v: i64 = as_ty[e].a;
        limit[v != 0] {
            if[as_variant[v].name != 0] {
                if[union_find_named[iset, as_variant[v].name, as_variant[v].len] == 0] {
                    union_add_variant[
                        iset,
                        cstr_at[as_variant[v].name],
                        as_variant[v].len,
                        as_variant[v].payload,
                    ];
                };
            } elif[union_find_type[iset, as_variant[v].payload] == 0] {
                union_add_variant[iset, cstr_at[0], 0, as_variant[v].payload];
            };
            set v = as_variant[v].next;
        };
        return;
    };
    if[union_find_type[iset, e] == 0] {
        union_add_variant[iset, cstr_at[0], 0, e];
    };
}
