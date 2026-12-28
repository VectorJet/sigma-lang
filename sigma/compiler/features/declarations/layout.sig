/*
 * features/declarations/layout — the shape of stores (book 5.2).
 *
 * Field offsets, sizes and alignment (plain, packed and bitfield stores),
 * and member lookup. A store reached while its own layout
 * is in progress is a store that contains itself.
 */

use[
    F_MUT,
    F_PACKED,
    F_UNION,
    SF_MUT,
    SK_FIELD,
    TY_ARRAY,
    TY_BOOL,
    TY_INT,
    TY_STORE,
    TY_TUPLE,
    TY_ULIT,
    TY_UNION,
    from defs
];
use[N_CONST, N_FIELD, N_FUNC, N_OPDECL, N_VARIANT from syntax];
use[cstr_at, fe_alloc, mem_eq from rt];
use[
    node_a,
    node_b,
    node_c,
    node_flags,
    node_kind,
    node_next,
    node_set_symbol,
    node_set_ty,
    node_src,
    node_symbol,
    node_ty,
    node_variant,
    from node
];
use[as_sym, as_ty, as_variant, sym_h from records];
use[assignable, ty_align, ty_bits, ty_cons, ty_int, ty_size from sigma::compiler::infrastructure::types::database];
use[cur_module, scope_mark, set_cur_module, sym_new from sigma::compiler::infrastructure::types::scope];
use[gget_G_stores, gset_G_stores from sigma::compiler::infrastructure::sema::modules];
use[msg_name, msg_types, node_name_is, sem_err, sem_types from sigma::compiler::infrastructure::sema::report];
use[enum_decl_for_type, enum_prepare from sigma::compiler::features::enums::model];
use[concrete_type from sigma::compiler::meta::ladder::concrete];
use[resolve_type from sigma::compiler::core::hooks];
use[check_value, gset_G_fn_mark from sigma::compiler::core::hooks];
use[
    field_default,
    field_name,
    field_name_len,
    field_type,
    store_constraint,
    store_members,
    from sigma::compiler::features::declarations::ast
];

// a store whose constraint is bitfield: fields occupy exact bit widths
// (book 5.2, 14.1)
export func is_bitfield_store[n: i64] return[i64] {
    expr c = store_constraint[n];
    if[c != 0 && node_name_is[c, "bitfield"] == 1] {
        return 1;
    };
    return 0;
}

// the bit width of a bitfield field: its declared integer width, one for
// bit/bool, and whole bytes for anything else
export func bitfield_field_bits[ft: i64] return[i64] {
    if[as_ty[ft].kind == TY_INT || as_ty[ft].kind == TY_ULIT] {
        return ty_bits[ft];
    };
    if[as_ty[ft].kind == TY_BOOL] {
        return 1;
    };
    return ty_size[ft] *% 8;
}

// field defaults met in pass 3, checked after pass 4: [field, module] pairs
mut G_defer_defaults: i64 = 0;
mut G_dd: i64             = 0;
mut G_ndd: i64            = 0;
mut G_capdd: i64          = 0;

export func set_defer_defaults[on: i64] {
    set G_defer_defaults = on;
}

func defer_default[m: i64] {
    @unsafe {
        if[G_ndd >= G_capdd] {
            mut ncap: i64 = G_capdd *% 2;
            if[ncap < 64] {
                set ncap = 64;
            };
            expr nb    = fe_alloc[ncap *% 16];
            mut i: i64 = 0;
            limit[i < G_ndd *% 16][i +%= 8] {
                set deref[bitcast[nb +% i, rawptr], i64] = deref[bitcast[G_dd +% i, rawptr], i64];
            };
            set G_dd    = nb;
            set G_capdd = ncap;
        };
        set deref[bitcast[G_dd +% G_ndd *% 16, rawptr], i64]      = m;
        set deref[bitcast[G_dd +% G_ndd *% 16 +% 8, rawptr], i64] = cur_module[];
        set G_ndd += 1;
    };
}

// a field's default fits its type (book 14.2.3); the check also annotates
// the default for lowering
export func check_field_default[m: i64] {
    expr ft = node_ty[m];
    gset_G_fn_mark[scope_mark[]];
    expr dt = check_value[field_default[m], ft];
    if[assignable[dt, ft] == 0] {
        sem_types[ft, dt];
        sem_err[
            "S011",
            field_default[m],
            msg_types["Default of type ", dt, " does not fit field type ", ft, ""],
        ];
    };
}

// the deferred defaults, each in its own module (after pass 4)
export func check_deferred_defaults[] {
    @unsafe {
        mut i: i64 = 0;
        limit[i < G_ndd][i +%= 1] {
            set_cur_module[deref[bitcast[G_dd +% i *% 16 +% 8, rawptr], i64]];
            check_field_default[deref[bitcast[G_dd +% i *% 16, rawptr], i64]];
        };
        set G_ndd = 0;
        set_cur_module[0];
    };
}

/*
 * store layout: fields in order, aligned as C does (book 14.x, 26.5). A
 * packed store aligns every field to one byte; a bitfield store allocates
 * fields in declaration order at exact bit offsets over one backing integer
 * whose width is the total (book 5.2).
 */
func store_layout_field[n: i64, m: i64, bf: i64, pk: i64, un: i64, state: i64] {
    @unsafe {
        guard[node_kind[m] == N_FIELD] else { return; };
        expr ft = concrete_type[resolve_type[field_type[m]], m, "A field"];
        node_set_ty[m, ft];
        store_ensure[ft, m];
        if[field_default[m] != 0] {
            if[G_defer_defaults == 1] {
                // pass 3 runs before function signatures are resolved (pass 4),
                // so a default that calls an imported function waits
                defer_default[m];
            } else {
                check_field_default[m];
            };
        };
        // two fields of one name (book 22.5.1: a generated store gets the
        // same check as a handwritten one)
        mut pm: i64 = node_c[n];
        limit[pm != 0 && pm != m] {
            if[node_kind[pm] == N_FIELD && mem_eq[field_name[pm], field_name_len[pm], cstr_at[field_name[m]], field_name_len[m]] == 1] {
                sem_err[
                    "D024",
                    m,
                    msg_name["Duplicate field '", field_name[m], field_name_len[m], "' in this store"],
                ];
                break;
            };
            set pm = node_next[pm];
        };
        expr idx     = deref[bitcast[state +% 24, rawptr], i64];
        expr fs      = sym_new[SK_FIELD, field_name[m], field_name_len[m], ft, m];
        set fs.aux   = idx;
        set fs.owner = n;
        if[(node_flags[m] & F_MUT) != 0] {
            set fs.flags = SF_MUT;
        };
        if[bf == 1] {
            set fs.id = deref[bitcast[state +% 8, rawptr], i64];
            set deref[bitcast[state +% 8, rawptr], i64] += bitfield_field_bits[ft];
        } else {
            mut fa: i64 = ty_align[ft];
            if[pk == 1] {
                set fa = 1;
            };
            if[un == 1] {
                set fs.id = 0;
                expr fsz  = ty_size[ft];
                if[fsz > deref[bitcast[state, rawptr], i64]] {
                    set deref[bitcast[state, rawptr], i64] = fsz;
                };
            } else {
                mut off: i64                           = deref[bitcast[state, rawptr], i64];
                set off                                = (off +% fa -% 1) / fa *% fa;
                set fs.id                              = off;
                set deref[bitcast[state, rawptr], i64] = off +% ty_size[ft];
            };
            if[fa > deref[bitcast[state +% 16, rawptr], i64]] {
                set deref[bitcast[state +% 16, rawptr], i64] = fa;
            };
        };
        node_set_symbol[m, fs];
        set deref[bitcast[state +% 24, rawptr], i64] += 1;
    };
}

func store_layout_finish[t: i64, bf: i64, pk: i64, un: i64, state: i64] {
    @unsafe {
        if[bf == 1] {
            mut bits: i64 = deref[bitcast[state +% 8, rawptr], i64];
            if[bits < 1] {
                set bits = 8;
            };
            expr bt            = ty_int[bits, 0];
            set as_ty[t].bytes = ty_size[bt];
            set as_ty[t].align = ty_align[bt];
            set as_ty[t].a     = bits;
        } else {
            mut off: i64 = deref[bitcast[state, rawptr], i64];
            mut al: i64  = deref[bitcast[state +% 16, rawptr], i64];
            if[un == 0] {
                if[pk == 1] {
                    set al = 1;
                } else {
                    set off = (off +% al -% 1) / al *% al;
                };
            };
            set as_ty[t].bytes = off;
            set as_ty[t].align = al;
        };
    };
}

export func store_layout[n: i64] {
    @unsafe {
        expr t = node_ty[n];
        if[as_ty[t].b == 1 || as_ty[t].align == 0 -% 1] {
            // done (TB = 1), or in progress
            return;
        };
        // mark in progress (recursion through a store field is S094)
        set as_ty[t].align = 0 -% 1;
        expr bf            = is_bitfield_store[n];
        mut pk: i64        = 0;
        if[(node_flags[n] & F_PACKED) != 0] {
            set pk = 1;
        };
        // store[union]: a C union, every field at offset 0 (book 26.4.3)
        mut un: i64 = 0;
        if[(node_flags[n] & F_UNION) != 0] {
            set un = 1;
        };
        expr state                                   = fe_alloc[32];
        set deref[bitcast[state, rawptr], i64]       = 0; // byte offset / union size
        set deref[bitcast[state +% 8, rawptr], i64]  = 0; // bit offset
        set deref[bitcast[state +% 16, rawptr], i64] = 1; // alignment
        set deref[bitcast[state +% 24, rawptr], i64] = 0; // field index
        // field types resolve in the store's own module: a sibling in a
        // directory package can reach the store first, with other imports
        expr sv_mod = cur_module[];
        set_cur_module[node_src[n]];
        mut m: i64 = store_members[n];
        limit[m != 0] {
            store_layout_field[n, m, bf, pk, un, state];
            set m = node_next[m];
        };
        set_cur_module[sv_mod];
        store_layout_finish[t, bf, pk, un, state];
        set as_ty[t].b = 1;
        gset_G_stores[ty_cons[n, gget_G_stores[]]];
    };
}

// a union reached while its own layout is in progress contains itself: an
// enum store whose variant payload leads back to it by value (book 14.10)
func union_ensure[t: i64, at: i64] {
    if[as_ty[t].align == 0 -% 1] {
        sem_err["S094", at, "A store cannot contain itself without indirection"];
        // no layout exists: leave a marker no later question can recurse on
        set as_ty[t].align = 0 -% 2;
        return;
    };
    if[as_ty[t].align < 0] {
        return;
    };
    expr decl = enum_decl_for_type[t];
    if[as_ty[t].b == 0 && decl != 0] {
        // declared further down: its variants are its size, so they are
        // built now, in its own module
        expr sv_mod = cur_module[];
        set_cur_module[node_src[decl]];
        enum_prepare[decl];
        set_cur_module[sv_mod];
    };
    if[as_ty[t].b == 0] {
        return;
    };
    set as_ty[t].align = 0 -% 1;
    mut v: i64         = as_ty[t].a;
    limit[v != 0] {
        if[as_variant[v].payload != 0] {
            store_ensure[as_variant[v].payload, at];
        };
        set v = as_variant[v].next;
    };
    if[as_ty[t].align == 0 -% 1] {
        set as_ty[t].align = 0;
    };
}

// an enum store: the variants' payload types are laid out like fields, so a
// payload leading back to the store by value is S094 before codegen sees it
export func enum_check_recursion[n: i64] {
    expr t = node_ty[n];
    if[as_ty[t].kind != TY_UNION || as_ty[t].align != 0] {
        return;
    };
    set as_ty[t].align = 0 -% 1;
    mut m: i64         = node_c[n];
    limit[m != 0] {
        if[node_kind[m] == N_VARIANT] {
            expr v = node_variant[m];
            if[v != 0 && as_variant[v].payload != 0] {
                store_ensure[as_variant[v].payload, m];
            };
        };
        set m = node_next[m];
    };
    if[as_ty[t].align == 0 -% 1] {
        set as_ty[t].align = 0;
    };
}

// lay out the stores a field type contains before using its size;
// a store reached while its own layout is in progress contains itself
export func store_ensure[t: i64, at: i64] {
    if[as_ty[t].kind == TY_ARRAY] {
        store_ensure[as_ty[t].a, at];
        return;
    };
    if[as_ty[t].kind == TY_TUPLE] {
        mut m: i64 = as_ty[t].a;
        limit[m != 0] {
            store_ensure[as_ty[m].a, at];
            set m = as_ty[m].b;
        };
        return;
    };
    if[as_ty[t].kind == TY_UNION] {
        union_ensure[t, at];
        return;
    };
    if[as_ty[t].kind != TY_STORE] {
        return;
    };
    if[as_ty[t].align == 0 -% 1] {
        sem_err["S094", at, "A store cannot contain itself without indirection"];
        set as_ty[t].align = 1;
        return;
    };
    if[as_ty[t].b == 0] {
        store_layout[as_ty[t].c];
    };
}

// member_find(store decl, name) -> field / op / const symbol, or 0
export func member_find[st: i64, name: i64, nlen: i64] return[i64] {
    mut m: i64 = node_c[st];
    limit[m != 0] {
        expr k = node_kind[m];
        if[(k == N_FIELD || k == N_OPDECL || k == N_FUNC || k == N_CONST) && mem_eq[node_a[m], node_b[m], cstr_at[name], nlen] == 1] {
            return sym_h[node_symbol[m]];
        };
        set m = node_next[m];
    };
    return 0;
}
