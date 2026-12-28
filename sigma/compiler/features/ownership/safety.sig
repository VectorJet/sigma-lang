/*
 * compiler/features/ownership/safety.sig — memory-safety analysis (book ch. 5): pointer
 * provenance (5.8), the escape invariants S012-S015 (5.9) with S064 for
 * closures that borrow (13.16.4), owned values S017/S020 (5.10),
 * invalidation and exclusivity S018/S019 (5.11), and definite
 * initialization S023 (5.14). Each function is checked on its own, in one
 * pass over its typed body.
 *
 * A provenance is a root: the local or parameter binding a scoped pointer
 * is valid under, or 0 for a static (unscoped) value. Bindings remember the
 * root of what they hold; a binding once given a scoped value stays scoped
 * (the analysis may report a binding that later holds only static values).
 *
 * Ownership is a compile-time qualifier (5.10): resolve_type drops `own`,
 * so it is read here from the declarations' type nodes.
 */

use[
    AK_CALL,
    AK_DROP,
    AK_FIELD,
    AK_FUNCREF,
    AK_IN,
    AK_INDEX,
    AK_INSTANCE,
    AK_LEN,
    AK_MODREF,
    AK_OPCALL,
    AK_OUT,
    AK_PANIC,
    AK_PRINT,
    AK_SCAN,
    AK_SLICE,
    AK_SWAP,
    AK_TAG,
    AK_TAKE,
    AK_VARIANT,
    F_FOREIGN,
    F_ISOLATED,
    F_PURE,
    F_RAW,
    F_READONLY,
    F_STACKENV,
    F_UNSAFE,
    SF_CAPTURE,
    SF_MUT,
    SK_FUNC,
    SK_GLOBAL,
    SK_LOCAL,
    SK_OP,
    SK_PARAM,
    TY_ANY,
    TY_ARRAY,
    TY_CLOSURE,
    TY_CSTR,
    TY_FUNC,
    TY_IFACE,
    TY_NULL,
    TY_PTR,
    TY_RAWPTR,
    TY_SLICE,
    TY_STORE,
    TY_STR,
    TY_TUPLE,
    TY_UNION,
    T_BANG,
    T_EQ,
    from defs
];
use[
    KW_INOUT,
    KW_NOESCAPE,
    KW_OWN,
    N_ADDR,
    N_APPLY,
    N_ARRAYLIT,
    N_AS,
    N_ASSIGN,
    N_ATTR,
    N_BINARY,
    N_BIND,
    N_BLOCK,
    N_BLOCKEXPR,
    N_BREAK,
    N_CATCH,
    N_CLOSURE,
    N_CONTINUE,
    N_DEFER,
    N_DEREF,
    N_EXPRSTMT,
    N_FIELD,
    N_FUNC,
    N_GUARD,
    N_HALT,
    N_HANDLE,
    N_IDENT,
    N_IF,
    N_LIMIT,
    N_MATCH,
    N_MEMBER,
    N_NAMEDARG,
    N_OPDECL,
    N_OVER,
    N_PARAM,
    N_RETURN,
    N_SET,
    N_STORE,
    N_TRY,
    N_TUPLE,
    N_TYPEUNION,
    N_UNARY,
    from syntax
];
use[
    buf_cstr,
    buf_cstr_copy,
    buf_new,
    cstr_at,
    fe_alloc,
    fe_grow,
    fe_perm_begin,
    fe_perm_end,
    mem_eq,
    range_is,
    from rt
];
use[
    node_a,
    node_b,
    node_binding,
    node_c,
    node_con,
    node_d,
    node_e,
    node_f,
    node_flags,
    node_kind,
    node_next,
    node_set_flags,
    node_ty,
    from node
];
use[as_sym, as_ty, as_variant, sym_h, sym_some, symbol, ty_h from records];
use[zork_ref, zork_symbol, zork_what from sigma::zork::context];
use[msg_name, sem_err, sem_once_begin, sem_once_end, sem_warn from sigma::compiler::infrastructure::sema::report];
use[ty_is_region from sigma::compiler::features::ownership::check];
use[assign_operator, assign_value, bind_init, bind_type from sigma::compiler::features::bindings::ast];
use[closure_captures from sigma::compiler::features::closures::ast];
use[
    block_statements,
    guard_condition,
    guard_failure,
    if_cond,
    if_else,
    if_then,
    return_value,
    from sigma::compiler::features::controlflow::ast
];
use[catch_operand from sigma::compiler::features::errors::ast];
use[
    addr_operand,
    apply_args,
    apply_callee,
    arraylit_elements,
    binary_lhs,
    binary_rhs,
    deref_operand,
    exprstmt_expr,
    ident_name,
    ident_name_len,
    member_object,
    namedarg_value,
    tuple_elements,
    unary_operand,
    from sigma::compiler::features::expressions::ast
];
use[func_body, func_params, func_ret, param_name, param_name_len from sigma::compiler::features::functions::ast];
use[
    limit_body,
    limit_cond,
    limit_init,
    limit_step,
    over_body,
    over_from,
    over_step,
    over_to,
    from sigma::compiler::features::loops::ast
];
use[match_arms, match_scrutinee from sigma::compiler::features::match::ast];
use[typeunion_member from sigma::compiler::features::types::ast];
use[
    handle_arms,
    handle_body,
    harm_block,
    harm_closure,
    harm_decl,
    harm_params,
    harm_result,
    from sigma::compiler::features::effects::ast
];
use[block_result from sigma::compiler::features::controlflow::ast];
use[F_ABORT, TY_VOID from defs];
use[node_set_symbol, node_symbol from node];

mut G_sf_tab: i64      = 0; // [binding, root, flags, scratch] entries for the current function
mut G_sf_n: i64        = 0;
mut G_sf_trail: i64    = 0; // [entry index, previous flags]: every flag change, for sf_rewind
mut G_sf_ntrail: i64   = 0;
mut G_sf_trailcap: i64 = 0;
mut G_sf_stamp: i64    = 0; // tags an entry's scratch word as belonging to one sf_merge
mut G_sf_gen: i64      = 0; // bumped per function: stale SSFIDX values are ignored
mut G_sf_cap: i64      = 0;
mut G_sf_put_min: i64  = 0; // the first entry given a root since the loop began
mut G_sf_fn: i64       = 0; // the function being checked
mut G_sf_ret: i64      = 0; // its return type
mut G_sf_ret_own: i64  = 0; // 1 when it returns an own value
mut G_sf_single: i64   = 0; // its one noescape pointer parameter, if exactly one
mut G_sf_from: i64     = 0; // return[T from a, b]: the named parameters' symbols
mut G_sf_nfrom: i64    = 0;
mut G_sf_level: i64    = 0; // effect level (book 17.9.1): 0 stateful, 1 pure,
// 2 readonly, 3 isolated, 4 unsafe

// does a value of type t carry an address (book 5.8)?
export func sf_bearing[t: i64] return[i64] {
    @unsafe {
        if[t == 0] {
            return 0;
        };
        expr k = deref[bitcast[t, rawptr], i64];
        if[k == TY_ARRAY] {
            return sf_bearing[as_ty[t].a];
        };
        if[k == TY_STORE] {
            return sf_store_bearing[t];
        };
        if[k == TY_UNION && as_ty[t].a != 0] {
            // as much as any variant's payload: i64!E holds no address
            mut v: i64 = as_ty[t].a;
            limit[v != 0][v = as_variant[v].next] {
                if[sf_bearing[as_variant[v].payload] == 1] {
                    return 1;
                };
            };
            return 0;
        };
        if[k == TY_TUPLE && as_ty[t].a != 0] {
            mut m: i64 = as_ty[t].a;
            limit[m != 0][m = as_ty[m].b] {
                if[sf_bearing[as_ty[m].a] == 1] {
                    return 1;
                };
            };
            return 0;
        };
        if[k == TY_PTR || k == TY_RAWPTR || k == TY_SLICE || k == TY_STR || k == TY_CSTR || k == TY_CLOSURE || k == TY_ANY || k == TY_UNION || k == TY_TUPLE || k == TY_IFACE] {
            return 1;
        };
        return 0;
    };
}

/*
 * a store bears provenance unless it is laid out and every field is plain
 * data (integers, floats, bools, chars, arrays and stores of them): a store
 * of only such fields holds no address, so a copy borrows nothing (an
 * io::handle is two i64 words and may be captured by an isolated closure).
 * A store not laid out yet (a generic template) is assumed to bear one.
 */
export func sf_store_bearing[t: i64] return[i64] {
    if[as_ty[t].b == 0] {
        return 1;
    };
    expr st = as_ty[t].c;
    if[st == 0] {
        return 1;
    };
    mut m: i64 = node_c[st];
    limit[m != 0] {
        if[node_kind[m] == N_FIELD] {
            expr ft = node_ty[m];
            if[ft == 0 || ft == t || sf_bearing[ft] == 1] {
                return 1;
            };
        };
        set m = node_next[m];
    };
    return 0;
}

// a view type: implicitly noescape as a parameter (book 5.9.1)
export func sf_is_view[t: i64] return[i64] {
    if[t != 0 && (as_ty[t].kind == TY_STR || as_ty[t].kind == TY_SLICE || as_ty[t].kind == TY_ANY)] {
        return 1;
    };
    return 0;
}

// may parameter p (an N_PARAM, or 0 when unknown) of type t receive a
// scoped pointer? noescape / inout, views, and aggregates the ABI passes
// by reference
export func sf_param_ok[p: i64, t: i64] return[i64] {
    @unsafe {
        if[p != 0 && (node_d[p] == KW_NOESCAPE || node_d[p] == KW_INOUT)] {
            return 1;
        };
        if[p != 0 && sf_type_own[node_c[p]] == 1] {
            // an own parameter takes the owned value: a move, not an escape
            return 1;
        };
        if[t == 0] {
            return 1;
        };
        expr k = deref[bitcast[t, rawptr], i64];
        if[k == TY_STR || k == TY_SLICE || k == TY_STORE || k == TY_ARRAY || k == TY_UNION || k == TY_TUPLE || k == TY_ANY] {
            return 1;
        };
        return 0;
    };
}

// a pointer-bearing noescape parameter: the candidates of the
// single-source rule
export func sf_param_counts[p: i64] return[i64] {
    expr t = node_ty[p];
    if[sf_bearing[t] == 0] {
        return 0;
    };
    if[node_d[p] == KW_NOESCAPE || node_d[p] == KW_INOUT] {
        return 1;
    };
    if[sf_type_own[node_c[p]] == 1] {
        // An owned slice takes the allocation, rather than borrowing the
        // caller's slice storage. It is not an implicit view parameter;
        // explicit noescape / inout annotations above still take precedence.
        return 0;
    };
    if[sf_is_view[t] == 1] {
        return 1;
    };
    return 0;
}

// ── the binding table ───────────────────────────────────────────────────

// entry flags
const SF_OWN: i64      = 1;  // holds an owned value
const SF_MOVED: i64    = 2;  // its owned value was moved out (S017)
const SF_DEAD: i64     = 4;  // its root was invalidated (S018)
const SF_UNINIT: i64   = 8;  // declared without a value, not zero-valid
const SF_ASSIGNED: i64 = 16; // ... and since assigned on every path
const SF_REPORTED: i64 = 32; // one diagnostic per binding

// the entry of binding s (0 when it is not tracked)
export func sf_find[s: ptr[symbol]] return[i64] {
    if[!sym_some[s] || s.sf_gen != G_sf_gen] {
        return 0;
    };
    return G_sf_tab +% s.sf_idx *% 32;
}

// the entry of binding s, created when missing
export func sf_entry[s: ptr[symbol]] return[i64] {
    @unsafe {
        expr en = sf_find[s];
        if[en != 0 || !sym_some[s]] {
            return en;
        };
        if[G_sf_n >= G_sf_cap] {
            set G_sf_tab = fe_grow[G_sf_tab, G_sf_cap *% 32];
            set G_sf_cap = G_sf_cap *% 2;
        };
        expr ne                                   = G_sf_tab +% G_sf_n *% 32;
        set s.sf_gen                              = G_sf_gen;
        set s.sf_idx                              = G_sf_n;
        set deref[bitcast[ne, rawptr], i64]       = sym_h[s];
        set deref[bitcast[ne +% 8, rawptr], i64]  = 0;
        set deref[bitcast[ne +% 16, rawptr], i64] = 0;
        set deref[bitcast[ne +% 24, rawptr], i64] = 0;
        set G_sf_n += 1;
        return ne;
    };
}

export func sf_get[s: i64] return[i64] {
    @unsafe {
        expr en = sf_find[as_sym[s]];
        if[en == 0] {
            return 0;
        };
        return deref[bitcast[en +% 8, rawptr], i64];
    };
}

export func sf_put[s: ptr[symbol], root: i64] {
    @unsafe {
        expr en = sf_entry[s];
        if[en != 0 && root != 0 && deref[bitcast[en +% 8, rawptr], i64] != root] {
            set deref[bitcast[en +% 8, rawptr], i64] = root;
            if[(en -% G_sf_tab) / 32 < G_sf_put_min] {
                set G_sf_put_min = (en -% G_sf_tab) / 32;
            };
            // remember the entry under its root for sf_invalidate; a cell
            // left behind by a later sf_put is skipped there
            expr c                             = fe_alloc[16];
            set deref[bitcast[c, rawptr], i64] = (en -% G_sf_tab) / 32;
            if[as_sym[root].sf_dep_gen == G_sf_gen] {
                set deref[bitcast[c +% 8, rawptr], i64] = as_sym[root].sf_deps;
            };
            set as_sym[root].sf_dep_gen = G_sf_gen;
            set as_sym[root].sf_deps    = c;
        };
    };
}

export func sf_flags[s: ptr[symbol]] return[i64] {
    @unsafe {
        expr en = sf_find[s];
        if[en == 0] {
            return 0;
        };
        return deref[bitcast[en +% 16, rawptr], i64];
    };
}

export func sf_set_flag[s: ptr[symbol], f: i64] {
    @unsafe {
        expr en = sf_entry[s];
        if[en != 0] {
            sf_wflags[en, deref[bitcast[en +% 16, rawptr], i64] | f];
        };
    };
}

export func sf_clear_flag[s: ptr[symbol], f: i64] {
    @unsafe {
        expr en = sf_find[s];
        if[en != 0] {
            sf_wflags[en, deref[bitcast[en +% 16, rawptr], i64] & (0 -% 1 -% f)];
        };
    };
}

// a local or parameter of this function (not a capture, not a global)
export func sf_is_frame_sym[s: ptr[symbol]] return[i64] {
    if[!sym_some[s]] {
        return 0;
    };
    if[(s.kind == SK_LOCAL || s.kind == SK_PARAM) && (s.flags & SF_CAPTURE) == 0] {
        return 1;
    };
    return 0;
}

// ── provenance ──────────────────────────────────────────────────────────

export func sf_ty[n: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    return node_ty[n];
}

// the root of the storage a place names (addr[place] is rooted there)
export func sf_root[n: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    expr k = node_kind[n];
    if[k == N_IDENT] {
        expr s = node_e[n];
        if[sf_is_frame_sym[as_sym[s]] == 1] {
            return s;
        };
        return 0;
    };
    if[k == N_MEMBER && node_f[n] == AK_FIELD] {
        expr ot = sf_ty[member_object[n]];
        if[ot != 0 && as_ty[ot].kind == TY_PTR] {
            return sf_through[member_object[n]];
        };
        return sf_root[member_object[n]];
    };
    if[k == N_APPLY && node_f[n] == AK_INDEX] {
        expr bt = sf_ty[apply_callee[n]];
        if[bt != 0 && as_ty[bt].kind == TY_ARRAY] {
            return sf_root[apply_callee[n]];
        };
        return sf_through[apply_callee[n]];
    };
    if[k == N_DEREF] {
        return sf_through[deref_operand[n]];
    };
    return 0;
}

// the root of memory reached through pointer value n: an owned binding
// lends a borrow rooted at itself (book 5.10), anything else its provenance
export func sf_through[n: i64] return[i64] {
    if[n != 0 && node_kind[n] == N_IDENT && (sf_flags[as_sym[node_e[n]]] & SF_OWN) != 0] {
        return node_e[n];
    };
    return sf_prov[n];
}

// the provenance of a value flowing into a slot of type dst: an array
// viewed as a slice or pointer is the address of its storage
export func sf_prov_as[n: i64, dst: i64] return[i64] {
    expr t = sf_ty[n];
    if[t != 0 && dst != 0 && as_ty[t].kind == TY_ARRAY && (as_ty[dst].kind == TY_SLICE || as_ty[dst].kind == TY_PTR || as_ty[dst].kind == TY_RAWPTR)] {
        return sf_root[n];
    };
    if[t != 0 && dst != 0 && as_ty[dst].kind == TY_ANY && as_ty[t].kind != TY_ANY] {
        // an any of a local points at the local (book 5.5)
        expr ar = sf_root[n];
        if[ar != 0] {
            return ar;
        };
    };
    return sf_prov[n];
}

// the first scoped provenance in an argument / element list
export func sf_join[first: i64] return[i64] {
    mut x: i64 = first;
    limit[x != 0] {
        mut v: i64 = x;
        if[node_kind[x] == N_NAMEDARG] {
            set v = namedarg_value[x];
        };
        expr r = sf_prov[v];
        if[r != 0] {
            return r;
        };
        set x = node_next[x];
    };
    return 0;
}

// the provenance of an r-value (0: static or not pointer-bearing)
export func sf_prov[n: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    if[node_ty[n] != 0 && sf_bearing[node_ty[n]] == 0] {
        // a value without an address has no provenance
        return 0;
    };
    expr k = node_kind[n];
    if[k == N_ADDR] {
        return sf_root[addr_operand[n]];
    };
    if[k == N_IDENT] {
        expr s = node_e[n];
        if[sf_is_frame_sym[as_sym[s]] == 1] {
            return sf_get[s];
        };
        return 0;
    };
    if[k == N_MEMBER] {
        if[node_f[n] == AK_FIELD] {
            expr mot = sf_ty[member_object[n]];
            if[mot != 0 && as_ty[mot].kind == TY_PTR] {
                return sf_through[member_object[n]];
            };
            return sf_prov[member_object[n]];
        };
        return 0;
    };
    if[k == N_DEREF] {
        return sf_through[deref_operand[n]];
    };
    if[k == N_AS || k == N_TRY] {
        return sf_prov[node_a[n]];
    };
    if[k == N_TUPLE || k == N_ARRAYLIT] {
        return sf_join[arraylit_elements[n]];
    };
    if[k == N_NAMEDARG] {
        return sf_prov[namedarg_value[n]];
    };
    if[k == N_CLOSURE] {
        return sf_closure_root[n];
    };
    if[k == N_HANDLE] {
        return sf_handle_prov[n];
    };
    if[k == N_APPLY] {
        expr ak = node_f[n];
        if[ak == AK_SLICE] {
            expr bt = sf_ty[apply_callee[n]];
            if[bt != 0 && as_ty[bt].kind == TY_ARRAY] {
                return sf_root[apply_callee[n]];
            };
            return sf_through[apply_callee[n]];
        };
        if[ak == AK_INDEX] {
            return sf_through[apply_callee[n]];
        };
        if[ak == AK_CALL] {
            return sf_call_result[n];
        };
        if[ak == AK_VARIANT || ak == AK_INSTANCE] {
            return sf_join[apply_args[n]];
        };
        return 0;
    };
    return 0;
}

// a closure is scoped by what it borrows, or by the scoped values it copies
export func sf_closure_root[n: i64] return[i64] {
    mut c: i64 = closure_captures[n];
    limit[c != 0] {
        mut src: i64 = c;
        if[node_kind[c] == N_APPLY] {
            set src = apply_args[c];
        };
        if[src != 0 && node_kind[src] == N_IDENT] {
            expr s = node_e[src];
            if[node_d[c] == 1 && sf_is_frame_sym[as_sym[s]] == 1] {
                return s;
            };
            expr r = sf_prov[src];
            if[r != 0] {
                return r;
            };
        };
        set c = node_next[c];
    };
    return 0;
}

// ── calls ───────────────────────────────────────────────────────────────

// the parameter list (N_PARAM nodes) of a call's callee, or 0
export func sf_callee_params[n: i64] return[i64] {
    expr callee = apply_callee[n];
    if[callee == 0] {
        return 0;
    };
    expr ck      = node_kind[callee];
    mut cok: i64 = 0;
    if[ck == N_IDENT || ck == N_MEMBER] {
        set cok = 1;
    };
    if[ck == N_APPLY && node_f[callee] == AK_FUNCREF] {
        // f[T][args]: the instantiated function sits on the inner apply
        set cok = 1;
    };
    if[cok == 0] {
        return 0;
    };
    expr s = node_binding[callee];
    if[!sym_some[s] || (s.kind != SK_FUNC && s.kind != SK_OP)] {
        return 0;
    };
    expr d = s.decl;
    if[d == 0 || (node_kind[d] != N_FUNC && node_kind[d] != N_OPDECL)] {
        return 0;
    };
    if[(node_flags[n] & F_RAW) != 0 && node_c[d] != 0] {
        // Store.op[args] on a namespace store: self is not an argument
        return node_next[node_c[d]];
    };
    return node_c[d];
}

// is the call's first parameter the implicit instance (inst.op[args])?
export func sf_has_self[n: i64] return[i64] {
    expr callee = apply_callee[n];
    if[node_kind[callee] == N_MEMBER && node_f[callee] == AK_OPCALL] {
        return 1;
    };
    return 0;
}

// S015 / S064: each argument against its parameter; then S019 and the
// call's moves (own parameters) and invalidations (inout parameters)
export func sf_check_call[n: i64] {
    sf_check_escapes[n];
    sf_call_effects[n];
}

export func sf_check_escapes[n: i64] {
    mut p: i64 = sf_callee_params[n];
    if[sf_has_self[n] == 1 && p != 0] {
        expr obj   = node_a[node_a[n]];
        expr st    = node_ty[p];
        mut r: i64 = sf_prov[obj];
        if[st != 0 && as_ty[st].kind == TY_PTR] {
            set r = sf_root[obj];
        };
        if[st != 0 && as_ty[st].kind == TY_IFACE] {
            // an interface op's self is borrowed for the call, as a store
            // instance is: the implementation sees it as its own store
            set r = 0;
        };
        if[r != 0 && sf_param_ok[p, st] == 0] {
            sf_escape_arg[obj, r];
        };
        set p = node_next[p];
    };
    mut a: i64 = apply_args[n];
    limit[a != 0] {
        mut v: i64 = a;
        if[node_kind[a] == N_NAMEDARG] {
            set v = namedarg_value[a];
        };
        mut pt: i64 = 0;
        if[p != 0] {
            set pt = node_ty[p];
        };
        if[p == 0 && sf_bearing[sf_ty[v]] == 1 && sf_param_ok[0, sf_ty[v]] == 0] {
            // an indirect call: the parameter cannot be noescape
            set pt = sf_ty[v];
        };
        if[p != 0 && node_kind[v] == N_CLOSURE && node_d[p] == KW_NOESCAPE] {
            // the callee cannot keep it: the environment can live in this frame
            node_set_flags[v, node_flags[v] | F_STACKENV];
        };
        if[p != 0 && sf_type_own[node_c[p]] == 1] {
            sf_check_own_closure[v, pt];
        };
        expr r = sf_prov_as[v, pt];
        if[r != 0 && sf_param_ok[p, pt] == 0] {
            sf_escape_arg[v, r];
        };
        if[p != 0] {
            set p = node_next[p];
        };
        set a = node_next[a];
    };
}

export func sf_escape_arg[v: i64, root: i64] {
    expr t = sf_ty[v];
    if[t != 0 && as_ty[t].kind == TY_CLOSURE] {
        zork_symbol[cstr_at[as_sym[root].name], as_sym[root].len];
        zork_what["argument"];
        sem_err[
            "S064",
            v,
            msg_name[
                "This closure borrows '",
                as_sym[root].name,
                as_sym[root].len,
                "' and cannot be passed to a parameter that is not noescape",
            ],
        ];
        return;
    };
    zork_symbol[cstr_at[as_sym[root].name], as_sym[root].len];
    zork_what["argument"];
    sem_err[
        "S015",
        v,
        msg_name[
            "Scoped pointer escape: a pointer rooted at '",
            as_sym[root].name,
            as_sym[root].len,
            "' passed to a parameter that is neither noescape nor inout",
        ],
    ];
}

// a function's return[T from a, b] clause: the N_IDENT list of names, or 0
export func sf_from_names[fn: i64] return[i64] {
    if[fn == 0 || (node_kind[fn] != N_FUNC && node_kind[fn] != N_OPDECL)] {
        return 0;
    };
    mut c: i64 = node_con[fn];
    limit[c != 0] {
        if[node_kind[c] == N_ATTR && range_is[node_a[c], node_b[c], "from"] == 1] {
            return node_c[c];
        };
        set c = node_next[c];
    };
    return 0;
}

// is parameter p named in the names list?
export func sf_from_lists[names: i64, p: i64] return[i64] {
    mut x: i64 = names;
    limit[x != 0] {
        if[ident_name_len[x] == param_name_len[p] && mem_eq[ident_name[x], ident_name_len[x], param_name[p], param_name_len[p]] == 1] {
            return 1;
        };
        set x = node_next[x];
    };
    return 0;
}

// may the current function return a value rooted at r?
export func sf_from_has[r: i64] return[i64] {
    @unsafe {
        mut i: i64 = 0;
        limit[i < G_sf_nfrom][i +%= 1] {
            if[deref[bitcast[G_sf_from +% i *% 8, rawptr], i64] == r] {
                return 1;
            };
        };
        return 0;
    };
}

// of two roots, the one a value keeps when it may borrow from either: a
// local of this frame over a parameter, a parameter this function may not
// return over one it may (so the result never outlives either source)
export func sf_tighter[a: i64, b: i64] return[i64] {
    if[a == 0] { return b; };
    if[b == 0] { return a; };
    if[as_sym[a].kind != SK_PARAM] { return a; };
    if[as_sym[b].kind != SK_PARAM] { return b; };
    if[a != G_sf_single && sf_from_has[a] == 0] { return a; };
    return b;
}

/*
 * the single-source rule (book 5.9.1): a callee with exactly one
 * pointer-bearing noescape parameter returns a value rooted at that
 * argument's root, unless its result is own (a fresh allocation); any
 * other callee returns a static value
 */
export func sf_call_result[n: i64] return[i64] {
    if[sf_bearing[node_ty[n]] == 0] {
        return 0;
    };
    expr params = sf_callee_params[n];
    if[params == 0] {
        return 0;
    };
    // an own result is a fresh allocation: it borrows from no argument
    expr odecl = sf_callee_decl[n];
    if[odecl != 0 && sf_type_own[node_d[odecl]] == 1] {
        return 0;
    };
    expr fcallee = apply_callee[n];
    if[fcallee != 0 && (node_kind[fcallee] == N_IDENT || node_kind[fcallee] == N_MEMBER) && node_e[fcallee] != 0 && node_binding[fcallee].kind == SK_FUNC && node_binding[fcallee].decl != 0 && (node_flags[node_binding[fcallee].decl] & F_FOREIGN) != 0] {
        // a foreign result has unknown provenance (book 26.4.3, 26.9)
        return 0;
    };
    // return[T from a, b]: the tightest root among the named arguments
    expr fnames = sf_from_names[odecl];
    if[fnames != 0] {
        mut best: i64 = 0;
        mut fidx: i64 = 0;
        mut fp: i64   = params;
        limit[fp != 0] {
            if[sf_from_lists[fnames, fp] == 1] {
                set best = sf_tighter[best, sf_arg_prov[n, params, fidx]];
                if[sf_is_ref_node[fp] == 1] {
                    // what the store owns, and not only what it holds
                    set best = sf_tighter[best, sf_root[sf_arg_value[n, params, fidx]]];
                };
            };
            set fidx += 1;
            set fp = node_next[fp];
        };
        return best;
    };
    mut count: i64 = 0;
    mut which: i64 = 0 -% 1;
    mut idx: i64   = 0;
    mut p: i64     = params;
    limit[p != 0] {
        if[sf_param_counts[p] == 1] {
            set count += 1;
            set which = idx;
        };
        set idx += 1;
        set p = node_next[p];
    };
    if[count != 1] {
        return 0;
    };
    return sf_arg_prov[n, params, which];
}

// call n's argument for parameter number which, or 0
func sf_arg_value[n: i64, params: i64, which: i64] return[i64] {
    expr args = fe_alloc[sf_call_argc[n] *% 16];
    expr cnt  = sf_call_args[n, args];
    if[which >= cnt || params == 0] {
        return 0;
    };
    @unsafe { return deref[bitcast[args +% which *% 16, rawptr], i64]; };
}

// the provenance of call n's argument for parameter number which (the
// instance is argument 0 of an op call)
export func sf_arg_prov[n: i64, params: i64, which: i64] return[i64] {
    mut p: i64 = params;
    mut i: i64 = 0;
    if[sf_has_self[n] == 1] {
        if[which == 0] {
            expr obj = node_a[node_a[n]];
            if[node_ty[p] != 0 && as_ty[node_ty[p]].kind == TY_PTR] {
                return sf_root[obj];
            };
            return sf_prov[obj];
        };
        set i = 1;
        set p = node_next[p];
    };
    mut a: i64 = apply_args[n];
    limit[a != 0 && p != 0] {
        if[i == which] {
            mut v: i64 = a;
            if[node_kind[a] == N_NAMEDARG] {
                set v = namedarg_value[a];
            };
            return sf_prov_as[v, node_ty[p]];
        };
        set i += 1;
        set p = node_next[p];
        set a = node_next[a];
    };
    return 0;
}

// ── places ──────────────────────────────────────────────────────────────

// where a place's storage lives: 0 this frame, 1 global, 2 behind a pointer
export func sf_place_kind[n: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    expr k = node_kind[n];
    if[k == N_IDENT] {
        expr s = node_binding[n];
        if[!sym_some[s]] {
            return 0;
        };
        if[s.kind == SK_GLOBAL] {
            return 1;
        };
        if[s.id == 0 -% 1] {
            return 2;
        };
        return 0;
    };
    if[k == N_MEMBER] {
        if[node_f[n] == AK_MODREF] {
            return 1;
        };
        expr ot = sf_ty[member_object[n]];
        if[ot != 0 && as_ty[ot].kind == TY_PTR] {
            return 2;
        };
        return sf_place_kind[member_object[n]];
    };
    if[k == N_APPLY && node_f[n] == AK_INDEX] {
        expr bt = sf_ty[apply_callee[n]];
        if[bt != 0 && as_ty[bt].kind == TY_ARRAY] {
            return sf_place_kind[apply_callee[n]];
        };
        return 2;
    };
    if[k == N_DEREF] {
        return 2;
    };
    return 0;
}

// the frame binding a local place belongs to
export func sf_place_sym[n: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    expr k = node_kind[n];
    if[k == N_IDENT] {
        expr s = node_e[n];
        if[sf_is_frame_sym[as_sym[s]] == 1] {
            return s;
        };
        return 0;
    };
    if[k == N_MEMBER || (k == N_APPLY && node_f[n] == AK_INDEX)] {
        return sf_place_sym[node_a[n]];
    };
    return 0;
}

// set place = value: S013 into a global, S014 through a pointer
export func sf_store[place: i64, value: i64] {
    expr r  = sf_prov_as[value, sf_ty[place]];
    expr pk = sf_place_kind[place];
    if[r != 0 && pk == 2 && sf_store_root[place] == r && ty_is_region[ty_h[as_sym[r].ty]] == 1] {
        // a region's memory may point into itself (book 5.12)
        return;
    };
    if[r != 0 && pk != 0] {
        zork_symbol[cstr_at[as_sym[r].name], as_sym[r].len];
        zork_what["store"];
        expr vt = sf_ty[value];
        if[vt != 0 && as_ty[vt].kind == TY_CLOSURE] {
            sem_err[
                "S064",
                value,
                msg_name[
                    "This closure borrows '",
                    as_sym[r].name,
                    as_sym[r].len,
                    "' and cannot be stored outside its frame",
                ],
            ];
        } elif[pk == 1 && as_sym[r].kind == SK_PARAM] {
            // the caller's memory: valid for this call only, whatever the caller passes
            sem_err[
                "S013",
                value,
                msg_name[
                    "Scoped pointer escape: the parameter '",
                    as_sym[r].name,
                    as_sym[r].len,
                    "' points into the caller's memory, which a global outlives; copy what it points at instead",
                ],
            ];
        } elif[pk == 1] {
            sem_err[
                "S013",
                value,
                msg_name[
                    "Scoped pointer escape: a pointer rooted at '",
                    as_sym[r].name,
                    as_sym[r].len,
                    "' stored into a global",
                ],
            ];
        } else {
            sem_err[
                "S014",
                value,
                msg_name[
                    "Scoped pointer escape: a pointer rooted at '",
                    as_sym[r].name,
                    as_sym[r].len,
                    "' stored through a pointer",
                ],
            ];
        };
        return;
    };
    if[pk == 0] {
        sf_put[as_sym[sf_place_sym[place]], r];
    };
}

// return value: S012 unless rooted at the single noescape parameter
export func sf_return[v: i64] {
    if[v == 0 || sf_bearing[G_sf_ret] == 0] {
        return;
    };
    expr r = sf_prov_as[v, G_sf_ret];
    if[r == 0 || r == G_sf_single || sf_from_has[r] == 1] {
        return;
    };
    zork_symbol[cstr_at[as_sym[r].name], as_sym[r].len];
    zork_what["return value"];
    expr vt = sf_ty[v];
    if[vt != 0 && as_ty[vt].kind == TY_CLOSURE] {
        sem_err[
            "S064",
            v,
            msg_name[
                "This closure borrows '",
                as_sym[r].name,
                as_sym[r].len,
                "' and cannot be returned",
            ],
        ];
        return;
    };
    sem_err[
        "S012",
        v,
        msg_name[
            "Scoped pointer escape: the returned pointer is rooted at '",
            as_sym[r].name,
            as_sym[r].len,
            "', which does not outlive this call",
        ],
    ];
}

// ── ownership (book 5.10) ───────────────────────────────────────────────

// does a type node say own (own T, own T | null, own T!E)?
export func sf_type_own[tn: i64] return[i64] {
    if[tn == 0] {
        return 0;
    };
    expr k = node_kind[tn];
    if[k == N_UNARY && node_a[tn] == KW_OWN] {
        return 1;
    };
    if[k == N_TYPEUNION] {
        mut m: i64 = typeunion_member[tn];
        limit[m != 0] {
            if[sf_type_own[m] == 1] {
                return 1;
            };
            set m = node_next[m];
        };
        return 0;
    };
    if[k == N_BINARY && node_a[tn] == T_BANG] {
        return sf_type_own[binary_lhs[tn]];
    };
    return 0;
}

// the declaration node of a call's callee (N_FUNC / N_OPDECL), or 0
export func sf_callee_decl[n: i64] return[i64] {
    mut callee: i64 = apply_callee[n];
    if[callee == 0] {
        return 0;
    };
    // (f[T][args]: sema leaves the instantiated function on the inner apply)
    mut ok: i64 = 0;
    if[node_kind[callee] == N_IDENT || node_kind[callee] == N_MEMBER] {
        set ok = 1;
    };
    if[node_kind[callee] == N_APPLY && node_f[callee] == AK_FUNCREF] {
        set ok = 1;
    };
    if[ok == 0] {
        return 0;
    };
    expr s = node_binding[callee];
    if[!sym_some[s] || (s.kind != SK_FUNC && s.kind != SK_OP)] {
        return 0;
    };
    expr d = s.decl;
    if[d == 0 || (node_kind[d] != N_FUNC && node_kind[d] != N_OPDECL)] {
        return 0;
    };
    return d;
}

// does expression n produce an owned value?
export func sf_expr_own[n: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    expr k = node_kind[n];
    if[k == N_IDENT] {
        if[(sf_flags[as_sym[node_e[n]]] & SF_OWN) != 0] {
            return 1;
        };
        return 0;
    };
    if[k == N_HANDLE] {
        return sf_expr_own[block_result[handle_body[n]]];
    };
    if[k == N_TRY || k == N_AS || k == N_CATCH] {
        return sf_expr_own[node_a[n]];
    };
    if[k == N_APPLY && node_f[n] == AK_CALL] {
        expr d = sf_callee_decl[n];
        if[d != 0 && sf_type_own[node_d[d]] == 1] {
            return 1;
        };
    };
    if[k == N_APPLY && (node_f[n] == AK_TAKE || node_f[n] == AK_SWAP)] {
        return sf_place_own[node_b[n]];
    };
    return 0;
}

// does a place in memory hold an owned value (a field declared own)?
export func sf_place_own[n: i64] return[i64] {
    if[n != 0 && node_kind[n] == N_MEMBER && node_f[n] == AK_FIELD] {
        expr fs = node_binding[n];
        if[sym_some[fs] && fs.decl != 0 && sf_type_own[node_c[fs.decl]] == 1] {
            return 1;
        };
    };
    return 0;
}

// an owned binding named directly: the source of a move
export func sf_own_ident[n: i64] return[i64] {
    if[n != 0 && node_kind[n] == N_IDENT && sf_is_frame_sym[as_sym[node_e[n]]] == 1 && (sf_flags[as_sym[node_e[n]]] & SF_OWN) != 0] {
        return node_e[n];
    };
    return 0;
}

// moving out of binding s: it becomes unavailable, and so does every
// pointer borrowed through it (an invalidation event)
export func sf_move[s: i64] {
    if[s == 0] {
        return;
    };
    sf_set_flag[as_sym[s], SF_MOVED];
    sf_invalidate[s];
}

// a value that moves when used here (init, assignment, own argument,
// return, instance field, variant payload)
export func sf_consume[v: i64] {
    if[sf_place_own[v] == 1] {
        zork_ref["5.10"];
        zork_what["owned value"];
        sem_err["S020", v, "Moving an owned value out of memory needs take[...] or swap[...]"];
        return;
    };
    sf_move[sf_own_ident[v]];
}

// ── invalidation (book 5.11) ────────────────────────────────────────────

export func sf_invalidate[root: i64] {
    @unsafe {
        if[as_sym[root].sf_dep_gen != G_sf_gen] {
            return;
        };
        mut c: i64 = as_sym[root].sf_deps;
        limit[c != 0] {
            expr en = G_sf_tab +% deref[bitcast[c, rawptr], i64] *% 32;
            if[deref[bitcast[en +% 8, rawptr], i64] == root && deref[bitcast[en, rawptr], i64] != root] {
                sf_wflags[en, deref[bitcast[en +% 16, rawptr], i64] | SF_DEAD];
            };
            set c = deref[bitcast[c +% 8, rawptr], i64];
        };
    };
}

// the root an argument lends: an owned binding lends itself
export func sf_arg_root[v: i64, pt: i64] return[i64] {
    expr os = sf_own_ident[v];
    if[os != 0] {
        return os;
    };
    return sf_prov_as[v, pt];
}

// the root call n lends for argument i, value v, of inout parameter p. A store
// that is named where a pointer to it is wanted (the instance of an op call), or
// passed by reference, is lent itself: what it holds is not all that borrows.
func sf_lent_root[n: i64, i: i64, v: i64, p: i64] return[i64] {
    expr t = sf_ty[v];
    if[t != 0 && as_ty[t].kind == TY_STORE && (as_ty[node_ty[p]].kind == TY_STORE || (i == 0 && sf_has_self[n] == 1))] {
        return sf_root[v];
    };
    return sf_arg_root[v, node_ty[p]];
}

// is binding s a store the caller passed by reference, without inout? The
// reference is implicitly noescape (book 5.9.1).
func sf_is_ref_param[s: i64] return[i64] {
    if[s == 0 || as_sym[s].kind != SK_PARAM] {
        return 0;
    };
    expr pn = as_sym[s].decl;
    return (pn != 0 && node_d[pn] != KW_INOUT && sf_is_ref_node[pn] == 1) as i64;
}

// does parameter pn take a store by reference?
func sf_is_ref_node[pn: i64] return[i64] {
    return (node_kind[pn] == N_PARAM && node_ty[pn] != 0 && as_ty[node_ty[pn]].kind == TY_STORE && sf_type_own[node_c[pn]] == 0) as i64;
}

// is binding s a parameter that only grants access (noescape or a view)?
export func sf_is_noescape_param[s: i64] return[i64] {
    if[s == 0 || as_sym[s].kind != SK_PARAM] {
        return 0;
    };
    expr pn = as_sym[s].decl;
    if[pn == 0 || node_kind[pn] != N_PARAM] {
        return 0;
    };
    if[node_d[pn] == KW_NOESCAPE] {
        return 1;
    };
    if[sf_type_own[node_c[pn]] == 1] {
        /*
         * Ownership is transferred into this frame; it is not a noescape
         * borrow of the caller's storage, even when the resolved type is a
         * slice (which is otherwise an implicit view parameter). An explicit
         * noescape annotation above still takes precedence.
         */
        return 0;
    };
    if[node_d[pn] == 0 && sf_is_view[node_ty[pn]] == 1] {
        return 1;
    };
    return 0;
}

// an upper bound on the entries sf_call_args writes for call n
export func sf_call_argc[n: i64] return[i64] {
    mut cnt: i64 = 1;
    mut a: i64   = apply_args[n];
    limit[a != 0] {
        set cnt += 1;
        set a = node_next[a];
    };
    return cnt;
}

// the arguments of a call as an array of [value, N_PARAM] pairs; returns
// the count (the instance of an op call is argument 0); out holds at
// least sf_call_argc[n] entries
export func sf_call_args[n: i64, out: i64] return[i64] {
    @unsafe {
        mut cnt: i64 = 0;
        mut p: i64   = sf_callee_params[n];
        if[sf_has_self[n] == 1 && p != 0] {
            set deref[bitcast[out, rawptr], i64]      = node_a[node_a[n]];
            set deref[bitcast[out +% 8, rawptr], i64] = p;
            set cnt                                   = 1;
            set p                                     = node_next[p];
        };
        mut a: i64 = apply_args[n];
        limit[a != 0] {
            mut v: i64 = a;
            if[node_kind[a] == N_NAMEDARG] {
                set v = namedarg_value[a];
            };
            set deref[bitcast[out +% cnt *% 16, rawptr], i64]      = v;
            set deref[bitcast[out +% cnt *% 16 +% 8, rawptr], i64] = p;
            set cnt += 1;
            if[p != 0] {
                set p = node_next[p];
            };
            set a = node_next[a];
        };
        return cnt;
    };
}

func sf_inout_conflict[args: i64, cnt: i64, i: i64, root: i64] return[i64] {
    @unsafe {
        mut j: i64 = 0;
        limit[j < cnt][j +%= 1] {
            if[j != i && sf_arg_root[deref[bitcast[args +% j *% 16, rawptr], i64], 0] == root] {
                return 1;
            };
        };
        return 0;
    };
}

func sf_check_inout_arg[n: i64, args: i64, cnt: i64, i: i64] {
    @unsafe {
        expr v = deref[bitcast[args +% i *% 16, rawptr], i64];
        expr p = deref[bitcast[args +% i *% 16 +% 8, rawptr], i64];
        guard[p != 0 && node_d[p] == KW_INOUT] else { return; };
        expr root = sf_lent_root[n, i, v, p];
        guard[root != 0] else { return; };
        if[sf_is_noescape_param[root] == 1 || sf_is_ref_param[root] == 1] {
            zork_symbol[cstr_at[as_sym[root].name], as_sym[root].len];
            zork_what["inout argument"];
            sem_err[
                "S019",
                v,
                msg_name[
                    "Exclusivity violation: '",
                    as_sym[root].name,
                    as_sym[root].len,
                    "' is a noescape parameter and cannot be lent inout",
                ],
            ];
        };
        if[sf_inout_conflict[args, cnt, i, root] == 1] {
            sem_err[
                "S019",
                v,
                msg_name[
                    "Exclusivity violation: this inout argument shares its root '",
                    as_sym[root].name,
                    as_sym[root].len,
                    "' with another argument",
                ],
            ];
        };
    };
}

func sf_apply_call_arg[n: i64, args: i64, i: i64] {
    @unsafe {
        expr v = deref[bitcast[args +% i *% 16, rawptr], i64];
        expr p = deref[bitcast[args +% i *% 16 +% 8, rawptr], i64];
        guard[p != 0] else { return; };
        if[sf_type_own[node_c[p]] == 1] {
            sf_consume[v];
        } elif[node_d[p] == KW_INOUT] {
            expr root = sf_lent_root[n, i, v, p];
            if[root != 0] {
                sf_invalidate[root];
            };
        };
    };
}

// S019 before the call; moves into own parameters and invalidation by
// inout parameters after it
export func sf_call_effects[n: i64] {
    expr args  = fe_alloc[sf_call_argc[n] *% 16];
    expr cnt   = sf_call_args[n, args];
    mut i: i64 = 0;
    limit[i < cnt][i +%= 1] {
        sf_check_inout_arg[n, args, cnt, i];
    };
    set i = 0;
    limit[i < cnt][i +%= 1] {
        sf_apply_call_arg[n, args, i];
    };
}

// ── initialization (book 5.14) ──────────────────────────────────────────

// is the all-zero bit pattern a value of type t?
export func sf_zero_valid[t: i64] return[i64] {
    @unsafe {
        if[t == 0] {
            return 1;
        };
        expr k = deref[bitcast[t, rawptr], i64];
        if[k == TY_PTR || k == TY_FUNC || k == TY_CLOSURE || k == TY_IFACE] {
            return 0;
        };
        if[k == TY_ARRAY] {
            return sf_zero_valid[as_ty[t].a];
        };
        if[k == TY_STORE] {
            expr sd = as_ty[t].c;
            if[sd == 0] {
                return 1;
            };
            mut m: i64 = node_c[sd];
            limit[m != 0] {
                if[node_kind[m] == N_FIELD && sf_zero_valid[node_ty[m]] == 0] {
                    return 0;
                };
                set m = node_next[m];
            };
            return 1;
        };
        if[k == TY_UNION] {
            // T | null is zero-valid (zero is null); otherwise the first variant
            mut v: i64 = as_ty[t].a;
            limit[v != 0] {
                if[as_variant[v].payload != 0 && as_ty[as_variant[v].payload].kind == TY_NULL] {
                    return 1;
                };
                set v = as_variant[v].next;
            };
            expr v0 = as_ty[t].a;
            if[v0 == 0 || as_variant[v0].payload == 0] {
                return 1;
            };
            return sf_zero_valid[as_variant[v0].payload];
        };
        return 1;
    };
}

// ── uses ────────────────────────────────────────────────────────────────

export func sf_report[s: i64, n: i64, code_text: cstr, a_text: cstr, b_text: cstr] {
    if[(sf_flags[as_sym[s]] & SF_REPORTED) != 0] {
        return;
    };
    sf_set_flag[as_sym[s], SF_REPORTED];
    sem_err[
        code_text,
        n,
        msg_name[a_text, as_sym[s].name, as_sym[s].len, b_text],
    ];
}

// a read of binding n: moved (S017), invalidated (S018), uninitialized
// (S023)
export func sf_use[n: i64] {
    expr s = node_e[n];
    if[sf_is_frame_sym[as_sym[s]] == 0] {
        return;
    };
    expr f = sf_flags[as_sym[s]];
    if[(f & SF_MOVED) != 0] {
        sf_report[s, n, "S017", "Use of '", "' after its owned value was moved"];
    } elif[(f & SF_DEAD) != 0] {
        sf_report[
            s,
            n,
            "S018",
            "Use of '",
            "' after its root was invalidated (moved, freed, or lent inout)",
        ];
    } elif[(f & SF_UNINIT) != 0 && (f & SF_ASSIGNED) == 0] {
        sf_report[
            s,
            n,
            "S023",
            "Read of '",
            "' before it is initialized on every path (its type has no zero value)",
        ];
    };
}

/*
 * ── flow: the flags at branches ─────────────────────────────────────────
 *
 * Every flag change is logged in G_sf_trail. A mark is the log position and
 * entry count before a branch; a capture lists the entries a branch touched
 * (plus those it created) with their flags; a rewind undoes the log back to
 * the mark. Entries created since the mark are left as they are. Untouched
 * entries keep the flags they had at the mark, and every combination below
 * leaves those alone, so a branch costs what it touches, not the whole
 * table.
 */

// set entry en's flags, logging the old ones
export func sf_wflags[en: i64, v: i64] {
    @unsafe {
        if[deref[bitcast[en +% 16, rawptr], i64] == v] {
            return;
        };
        if[G_sf_ntrail >= G_sf_trailcap] {
            set G_sf_trail    = fe_grow[G_sf_trail, G_sf_trailcap *% 16];
            set G_sf_trailcap = G_sf_trailcap *% 2;
        };
        expr t                                  = G_sf_trail +% G_sf_ntrail *% 16;
        set deref[bitcast[t, rawptr], i64]      = (en -% G_sf_tab) / 32;
        set deref[bitcast[t +% 8, rawptr], i64] = deref[bitcast[en +% 16, rawptr], i64];
        set G_sf_ntrail += 1;
        set deref[bitcast[en +% 16, rawptr], i64] = v;
    };
}

// [log position, entry count]
export func sf_mark[] return[i64] {
    @unsafe {
        expr m                                  = fe_alloc[16];
        set deref[bitcast[m, rawptr], i64]      = G_sf_ntrail;
        set deref[bitcast[m +% 8, rawptr], i64] = G_sf_n;
        return m;
    };
}

// a fresh stamp for marking entries in their scratch word: the stamp in
// the high half, a position in the low half
export func sf_new_stamp[] return[i64] {
    set G_sf_stamp += 1;
    return G_sf_stamp << 32;
}

export func sf_stamped[en: i64, st: i64] return[i64] {
    @unsafe {
        if[(deref[bitcast[en +% 24, rawptr], i64] & (0 -% 4294967296)) == st] {
            return 1;
        };
        return 0;
    };
}

// the flags since mark m as [entry count, items, (index, flags) ...]
export func sf_capture[m: i64] return[i64] {
    @unsafe {
        expr n0                            = deref[bitcast[m +% 8, rawptr], i64];
        expr room                          = G_sf_ntrail -% deref[bitcast[m, rawptr], i64] +% G_sf_n -% n0;
        expr c                             = fe_alloc[16 +% room *% 16];
        set deref[bitcast[c, rawptr], i64] = G_sf_n;
        mut k: i64                         = 0;
        expr st                            = sf_new_stamp[];
        mut t: i64                         = deref[bitcast[m, rawptr], i64];
        limit[t < G_sf_ntrail][t +%= 1] {
            expr i  = deref[bitcast[G_sf_trail +% t *% 16, rawptr], i64];
            expr en = G_sf_tab +% i *% 32;
            if[i < n0 && sf_stamped[en, st] == 0] {
                set deref[bitcast[en +% 24, rawptr], i64]           = st;
                set deref[bitcast[c +% 16 +% k *% 16, rawptr], i64] = i;
                set deref[bitcast[c +% 24 +% k *% 16, rawptr], i64] = deref[bitcast[en +% 16, rawptr], i64];
                set k += 1;
            };
        };
        mut i2: i64 = n0;
        limit[i2 < G_sf_n][i2 +%= 1] {
            set deref[bitcast[c +% 16 +% k *% 16, rawptr], i64] = i2;
            set deref[
                bitcast[c +% 24 +% k *% 16, rawptr],
                i64,
            ] = deref[bitcast[G_sf_tab +% i2 *% 32 +% 16, rawptr], i64];
            set k += 1;
        };
        set deref[bitcast[c +% 8, rawptr], i64] = k;
        return c;
    };
}

// undo every flag change since mark m on the entries that existed then
export func sf_rewind[m: i64] {
    @unsafe {
        expr n0    = deref[bitcast[m +% 8, rawptr], i64];
        mut t: i64 = G_sf_ntrail -% 1;
        limit[t >= deref[bitcast[m, rawptr], i64]][t -%= 1] {
            expr i = deref[bitcast[G_sf_trail +% t *% 16, rawptr], i64];
            if[i < n0] {
                set deref[
                    bitcast[
                        G_sf_tab +% i *% 32 +% 16,
                        rawptr,
                    ],
                    i64,
                ] = deref[bitcast[G_sf_trail +% t *% 16 +% 8, rawptr], i64];
            };
        };
        set G_sf_ntrail = deref[bitcast[m, rawptr], i64];
    };
}

// put a capture's flags back (after a rewind)
export func sf_apply[c: i64] {
    @unsafe {
        mut k: i64 = 0;
        limit[k < deref[bitcast[c +% 8, rawptr], i64]][k +%= 1] {
            sf_wflags[
                G_sf_tab +% deref[bitcast[c +% 16 +% k *% 16, rawptr], i64] *% 32,
                deref[bitcast[c +% 24 +% k *% 16, rawptr], i64],
            ];
        };
    };
}

// two paths meet: assigned on both, moved / dead / reported on either
export func sf_mflags[fx: i64, fy: i64] return[i64] {
    expr both   = fx & fy & SF_ASSIGNED;
    expr either = (fx | fy) & (SF_MOVED | SF_DEAD | SF_REPORTED);
    return (fx & (SF_OWN | SF_UNINIT)) | both | either;
}

// captures x and y (taken from one mark, after a rewind) merged over x's
// entries; y's entries past x's count are not part of the result
export func sf_merge[x: i64, y: i64] return[i64] {
    @unsafe {
        expr c                             = fe_alloc[16 +% (deref[bitcast[x +% 8, rawptr], i64] +% deref[bitcast[y +% 8, rawptr], i64]) *% 16];
        set deref[bitcast[c, rawptr], i64] = deref[bitcast[x, rawptr], i64];
        mut k: i64                         = 0;
        // x's flags by entry, through the scratch word
        expr sx    = sf_new_stamp[];
        mut a: i64 = 0;
        limit[a < deref[bitcast[x +% 8, rawptr], i64]][a +%= 1] {
            set deref[
                bitcast[G_sf_tab +% deref[bitcast[x +% 16 +% a *% 16, rawptr], i64] *% 32 +% 24, rawptr],
                i64,
            ] = sx | a;
        };
        expr sy    = sf_new_stamp[];
        mut b: i64 = 0;
        limit[b < deref[bitcast[y +% 8, rawptr], i64]][b +%= 1] {
            expr i  = deref[bitcast[y +% 16 +% b *% 16, rawptr], i64];
            expr en = G_sf_tab +% i *% 32;
            if[i < deref[bitcast[x, rawptr], i64]] {
                mut fx: i64 = deref[bitcast[en +% 16, rawptr], i64];
                if[sf_stamped[en, sx] == 1] {
                    set fx = deref[
                        bitcast[x +% 24 +% (deref[bitcast[en +% 24, rawptr], i64] & 4294967295) *% 16, rawptr],
                        i64,
                    ];
                };
                set deref[bitcast[c +% 16 +% k *% 16, rawptr], i64] = i;
                set deref[
                    bitcast[
                        c +% 24 +% k *% 16,
                        rawptr,
                    ],
                    i64,
                ] = sf_mflags[fx, deref[bitcast[y +% 24 +% b *% 16, rawptr], i64]];
                set k += 1;
            };
            set deref[bitcast[en +% 24, rawptr], i64] = sy;
        };
        set a = 0;
        limit[a < deref[bitcast[x +% 8, rawptr], i64]][a +%= 1] {
            expr i  = deref[bitcast[x +% 16 +% a *% 16, rawptr], i64];
            expr en = G_sf_tab +% i *% 32;
            if[sf_stamped[en, sy] == 0] {
                // not on y's list: y left it as it was at the mark
                expr fx     = deref[bitcast[x +% 24 +% a *% 16, rawptr], i64];
                mut fy: i64 = fx;
                if[i < deref[bitcast[y, rawptr], i64]] {
                    set fy = deref[bitcast[en +% 16, rawptr], i64];
                };
                set deref[bitcast[c +% 16 +% k *% 16, rawptr], i64] = i;
                set deref[bitcast[c +% 24 +% k *% 16, rawptr], i64] = sf_mflags[fx, fy];
                set k += 1;
            };
        };
        set deref[bitcast[c +% 8, rawptr], i64] = k;
        return c;
    };
}

// a loop body may run zero times: assignments do not count after it,
// moves and invalidations do (m is the mark before the body). Which of these
// are new on a binding from outside it is the result.
func sf_after_loop[m: i64] return[i64] {
    mut fresh: i64 = 0;
    @unsafe {
        expr body = sf_capture[m];
        sf_rewind[m];
        mut k: i64 = 0;
        limit[k < deref[bitcast[body +% 8, rawptr], i64]][k +%= 1] {
            expr i = deref[bitcast[body +% 16 +% k *% 16, rawptr], i64];
            if[i < deref[bitcast[m +% 8, rawptr], i64]] {
                expr en  = G_sf_tab +% i *% 32;
                expr was = deref[bitcast[en +% 16, rawptr], i64];
                expr add = deref[bitcast[body +% 24 +% k *% 16, rawptr], i64] & (SF_MOVED | SF_DEAD | SF_REPORTED);
                sf_wflags[en, was | add];
                set fresh = fresh | (add & ~was & (SF_MOVED | SF_DEAD));
            };
        };
    };
    return fresh;
}

/*
 * cond, body and post_ of a loop, as they run on every turn. What the end of a
 * turn leaves (a binding moved, invalidated, or given something scoped) the next
 * turn starts with, so when there is any the loop is walked once more from there.
 */
func sf_loop[cond: i64, body: i64, post_: i64] {
    expr outer       = G_sf_put_min;
    expr known       = G_sf_n;
    set G_sf_put_min = known;
    sf_node[cond];
    expr pre = sf_mark[];
    sf_node[body];
    sf_node[post_];
    expr fresh = sf_after_loop[pre];
    if[(fresh != 0 || G_sf_put_min < known) && sf_exits[body] == 0] {
        sf_forget[known];
        sf_node[cond];
        expr again = sf_mark[];
        sf_node[body];
        sf_node[post_];
        sf_after_loop[again];
    };
    if[outer < G_sf_put_min] {
        set G_sf_put_min = outer;
    };
}

// the bindings of a loop's body, entries from first on, are new on every turn
func sf_forget[first: i64] {
    mut i: i64 = first;
    limit[i < G_sf_n][i +%= 1] {
        sf_wflags[G_sf_tab +% i *% 32, 0];
    };
}

// does control leave the enclosing flow at the end of n?
export func sf_exits[n: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    expr k = node_kind[n];
    if[k == N_RETURN || k == N_HALT || k == N_BREAK || k == N_CONTINUE] {
        return 1;
    };
    if[k == N_BLOCK] {
        mut x: i64 = block_statements[n];
        limit[x != 0] {
            if[sf_exits[x] == 1] {
                return 1;
            };
            set x = node_next[x];
        };
        return 0;
    };
    if[k == N_IF && node_c[n] != 0] {
        if[sf_exits[if_then[n]] == 1 && sf_exits[if_else[n]] == 1] {
            return 1;
        };
        return 0;
    };
    if[k == N_APPLY && node_f[n] == AK_PANIC] {
        return 1;
    };
    if[k == N_EXPRSTMT] {
        return sf_exits[exprstmt_expr[n]];
    };
    return 0;
}

// ── the walk ────────────────────────────────────────────────────────────

export func sf_list[first: i64] {
    mut x: i64 = first;
    limit[x != 0] {
        sf_node[x];
        set x = node_next[x];
    };
}

// if / elif / else: each branch from the same state, merged after
export func sf_if[n: i64] {
    sf_node[if_cond[n]];
    expr pre = sf_mark[];
    sf_node[if_then[n]];
    expr t_exit     = sf_exits[if_then[n]];
    expr after_then = sf_capture[pre];
    sf_rewind[pre];
    mut e_exit: i64 = 0;
    if[if_else[n] != 0] {
        sf_node[if_else[n]];
        set e_exit = sf_exits[if_else[n]];
    };
    expr after_else = sf_capture[pre];
    sf_rewind[pre];
    if[e_exit == 1 && t_exit == 0] {
        sf_apply[after_then];
    } elif[t_exit == 0 && e_exit == 0] {
        sf_apply[sf_merge[after_then, after_else]];
    } else {
        // the else path's state carries on (both exiting: as it was)
        sf_apply[after_else];
    };
}

// A guard's failure branch always exits; only the successful path continues.
// Analyze the branch for invalid uses, then discard its state changes.
export func sf_guard[n: i64] {
    sf_node[guard_condition[n]];
    expr pre = sf_mark[];
    sf_node[guard_failure[n]];
    sf_rewind[pre];
}

// Ok[p] => on a call that returns `own T!E`: p owns the block (book 5.10)
export func sf_own_payload[pat: i64, scrut: i64] {
    if[pat == 0 || node_kind[pat] != N_APPLY || node_a[pat] == 0 || node_kind[node_a[pat]] != N_IDENT] {
        return;
    };
    expr head = node_a[pat];
    if[range_is[node_a[head], node_b[head], "Ok"] != 1] {
        return;
    };
    expr a = node_b[pat];
    if[a == 0 || node_kind[a] != N_IDENT || node_next[a] != 0] {
        return;
    };
    expr s = node_binding[a];
    if[!sym_some[s]] {
        return;
    };
    sf_entry[s];
    sf_put[s, sf_prov_as[scrut, ty_h[s.ty]]];
    sf_set_flag[s, SF_OWN];
}

// what pattern pat takes out of a value rooted at root is rooted there too
func sf_pattern_root[pat: i64, root: i64] {
    if[pat == 0 || root == 0] {
        return;
    };
    expr k = node_kind[pat];
    if[k == N_IDENT] {
        expr s = node_binding[pat];
        if[sym_some[s] && sf_is_frame_sym[s] == 1 && sf_bearing[ty_h[s.ty]] == 1] {
            sf_entry[s];
            sf_put[s, root];
        };
        return;
    };
    mut x: i64 = 0;
    if[k == N_APPLY] {
        set x = apply_args[pat];
    } elif[k == N_TUPLE] {
        set x = tuple_elements[pat];
    };
    limit[x != 0][x = node_next[x]] {
        sf_pattern_root[x, root];
    };
}

export func sf_match[n: i64] {
    sf_node[match_scrutinee[n]];
    expr root      = sf_prov[match_scrutinee[n]];
    expr pre       = sf_mark[];
    mut acc: i64   = 0;
    mut arm: i64   = match_arms[n];
    expr scrut_own = sf_expr_own[match_scrutinee[n]];
    limit[arm != 0] {
        sf_node[node_b[arm]];
        if[scrut_own == 1] {
            sf_own_payload[node_a[arm], match_scrutinee[n]];
        };
        sf_pattern_root[node_a[arm], root];
        sf_node[node_c[arm]];
        if[sf_exits[node_c[arm]] == 0] {
            expr cur = sf_capture[pre];
            sf_rewind[pre];
            if[acc == 0] {
                set acc = cur;
            } else {
                set acc = sf_merge[acc, cur];
            };
        } else {
            sf_rewind[pre];
        };
        set arm = node_next[arm];
    };
    if[acc != 0] {
        sf_apply[acc];
    };
}

// set place = value
export func sf_set[n: i64] {
    expr place = node_a[n];
    expr value = assign_value[n];
    sf_effect_write[n, place];
    mut plain: i64 = 0;
    if[assign_operator[n] == T_EQ || assign_operator[n] == 0] {
        set plain = 1;
    };
    if[node_kind[place] != N_IDENT || plain == 0] {
        sf_node[place];
    };
    sf_node[value];
    if[plain == 0] {
        return;
    };
    sf_store[place, value];
    sf_consume[value];
    if[node_kind[place] == N_IDENT] {
        expr ps = node_binding[place];
        expr pf = sf_flags[ps];
        if[sf_is_frame_sym[ps] == 1 && (pf & SF_OWN) != 0 && (pf & SF_MOVED) == 0 && ((pf & SF_UNINIT) == 0 || (pf & SF_ASSIGNED) != 0)] {
            // the old block is not freed by overwriting it (book 5.10)
            zork_symbol[cstr_at[ps.name], ps.len];
            zork_what["assignment"];
            sem_warn[
                "W038",
                n,
                msg_name[
                    "Overwriting '",
                    ps.name,
                    ps.len,
                    "' while it may still own a block leaks that block (free or move it first)",
                ],
            ];
        };
        if[sf_is_frame_sym[ps] == 1] {
            // rebinding a pointer-bearing root ends what was borrowed from
            // it; the binding itself is available again
            if[sf_bearing[ty_h[ps.ty]] == 1] {
                sf_invalidate[sym_h[ps]];
            };
            sf_clear_flag[ps, SF_MOVED | SF_DEAD];
            sf_set_flag[ps, SF_ASSIGNED];
            if[sf_expr_own[value] == 1] {
                sf_set_flag[ps, SF_OWN];
            };
        };
    };
}

export func sf_bind[n: i64] {
    expr init = bind_init[n];
    sf_node[init];
    expr s = node_binding[n];
    if[!sym_some[s]] {
        return;
    };
    sf_entry[s];
    if[init != 0] {
        sf_put[s, sf_prov_as[init, ty_h[s.ty]]];
        if[sf_type_own[bind_type[n]] == 1] {
            sf_check_own_closure[init, ty_h[s.ty]];
        };
        if[sf_type_own[bind_type[n]] == 1 || sf_expr_own[init] == 1] {
            sf_set_flag[s, SF_OWN];
        };
        sf_consume[init];
    } else {
        if[sf_type_own[bind_type[n]] == 1] {
            sf_set_flag[s, SF_OWN];
        };
        if[sf_zero_valid[ty_h[s.ty]] == 0 || sf_type_own[bind_type[n]] == 1] {
            sf_set_flag[s, SF_UNINIT];
        };
    };
}

// closure captures (13.16.2): move[x] moves, value[x] of an owned value
// copies it (S020), borrow[x] reads it
export func sf_closure[n: i64] {
    mut c: i64 = closure_captures[n];
    limit[c != 0] {
        mut src: i64 = c;
        if[node_kind[c] == N_APPLY] {
            set src = apply_args[c];
        };
        if[src != 0 && node_kind[src] == N_IDENT] {
            sf_use[src];
            expr os = sf_own_ident[src];
            if[os != 0] {
                if[node_d[c] == 2] {
                    sf_move[os];
                } elif[node_d[c] == 0] {
                    zork_symbol[
                        cstr_at[as_sym[os].name],
                        as_sym[os].len,
                    ];
                    zork_what["capture"];
                    sem_err[
                        "S020",
                        c,
                        msg_name[
                            "value[",
                            as_sym[os].name,
                            as_sym[os].len,
                            "] would copy an owned value; capture it with move[...]",
                        ],
                    ];
                };
            };
        };
        set c = node_next[c];
    };
}

// ── handlers (book 17.9.5) ──────────────────────────────────────────────

// where a value rooted at r in an arm is rooted outside it: a capture
// stands for the binding it captures
func sf_outside[r: i64] return[i64] {
    if[r != 0 && as_sym[r].id == 0 -% 1 && as_sym[r].decl != 0] {
        return node_e[as_sym[r].decl];
    };
    return r;
}

func sf_handle_prov[n: i64] return[i64] {
    expr r = sf_prov_as[block_result[handle_body[n]], node_ty[n]];
    if[r != 0] {
        return r;
    };
    mut h: i64 = handle_arms[n];
    limit[h != 0] {
        if[(node_flags[harm_decl[h]] & F_ABORT) != 0] {
            expr a = node_symbol[h]; // sf_arm's finding
            if[sym_some[a]] {
                return sym_h[a];
            };
        };
        set h = node_next[h];
    };
    return 0;
}

/*
 * the arms run at any operation of the body, any number of times: what the
 * body moved at any point is gone for them, and they cannot move or keep
 * anything themselves. After an abort the body may have stopped anywhere.
 */
func sf_handle[n: i64] {
    mut h: i64      = handle_arms[n];
    mut leaves: i64 = 0;
    limit[h != 0] {
        if[(node_flags[harm_decl[h]] & F_ABORT) != 0] {
            set leaves = 1;
        };
        set h = node_next[h];
    };
    expr pre = sf_mark[];
    sf_node[handle_body[n]];
    if[node_ty[n] != 0 && as_ty[node_ty[n]].kind != TY_VOID] {
        sf_consume[block_result[handle_body[n]]];
    };
    @unsafe {
        expr from_ = deref[bitcast[pre, rawptr], i64];
        expr to_   = G_sf_ntrail;
        set h      = handle_arms[n];
        limit[h != 0] {
            sf_arm[h, from_, to_];
            set h = node_next[h];
        };
    };
    if[leaves == 1] {
        sf_after_loop[pre];
    };
}

// was the binding of table entry i moved, or its root lost, between two
// points of the trail? -> those flags
func sf_lost[i: i64, from_: i64, to_: i64] return[i64] {
    @unsafe {
        mut f: i64 = deref[bitcast[G_sf_tab +% i *% 32 +% 16, rawptr], i64];
        mut t: i64 = from_;
        limit[t < to_][t +%= 1] {
            if[deref[bitcast[G_sf_trail +% t *% 16, rawptr], i64] == i] {
                set f = f | deref[bitcast[G_sf_trail +% t *% 16 +% 8, rawptr], i64];
            };
        };
        return f & (SF_MOVED | SF_DEAD);
    };
}

func sf_arm[h: i64, from_: i64, to_: i64] {
    expr clo = harm_closure[h];
    if[clo == 0] {
        return;
    };
    expr pre   = sf_mark[];
    expr first = G_sf_n;
    mut c: i64 = closure_captures[clo];
    limit[c != 0] {
        expr cs = node_symbol[c];
        expr os = node_binding[c];
        if[sym_some[cs] && sym_some[os] && sf_is_frame_sym[os] == 1] {
            // followed as a binding of this function while the arm is walked
            set cs.flags = cs.flags & (0 -% 1 -% SF_CAPTURE);
            sf_entry[os];
            sf_entry[cs];
            sf_put[cs, sf_root_of[os]];
            sf_set_flag[cs, (sf_flags[os] & (SF_OWN | SF_UNINIT | SF_ASSIGNED)) | sf_lost[os.sf_idx, from_, to_]];
        };
        set c = node_next[c];
    };
    mut p: i64 = harm_params[h];
    limit[p != 0] {
        if[node_e[p] != 0] {
            sf_entry[as_sym[node_e[p]]];
        };
        set p = node_next[p];
    };
    // `resume v` is a return of the operation's type
    expr ret         = G_sf_ret;
    expr own_        = G_sf_ret_own;
    expr single      = G_sf_single;
    expr nfrom       = G_sf_nfrom;
    set G_sf_ret     = node_ty[harm_decl[h]];
    set G_sf_ret_own = sf_type_own[func_ret[harm_decl[h]]];
    set G_sf_single  = 0;
    set G_sf_nfrom   = 0;
    sf_node[harm_block[h]];
    // the value an aborting arm gives leaves its frame
    if[(node_flags[harm_decl[h]] & F_ABORT) != 0 && sf_bearing[harm_result[h]] == 1] {
        expr v = block_result[harm_block[h]];
        expr r = sf_prov_as[v, harm_result[h]];
        node_set_symbol[h, as_sym[sf_outside[r]]];
        if[r != 0 && as_sym[r].id != 0 -% 1 && as_sym[r].sf_gen == G_sf_gen && as_sym[r].sf_idx >= first] {
            zork_symbol[cstr_at[as_sym[r].name], as_sym[r].len];
            zork_what["handler arm"];
            sem_err[
                "S012",
                v,
                msg_name[
                    "Scoped pointer escape: the value of this arm is rooted at '",
                    as_sym[r].name,
                    as_sym[r].len,
                    "', which ends with the arm",
                ],
            ];
        };
    };
    set G_sf_ret     = ret;
    set G_sf_ret_own = own_;
    set G_sf_single  = single;
    set G_sf_nfrom   = nfrom;
    set c            = closure_captures[clo];
    limit[c != 0] {
        expr cs      = node_symbol[c];
        expr os      = node_binding[c];
        set cs.flags = cs.flags | SF_CAPTURE;
        if[sf_find[cs] != 0 && (sf_flags[cs] & SF_MOVED) != 0 && sf_lost[os.sf_idx, from_, to_] == 0] {
            zork_ref["17.9.5"];
            zork_what["handler arm"];
            zork_symbol[cstr_at[cs.name], cs.len];
            sem_err[
                "S127",
                h,
                msg_name[
                    "This arm moves '",
                    cs.name,
                    cs.len,
                    "', but it runs once for every operation: only a value of its own can be moved",
                ],
            ];
        };
        set c = node_next[c];
    };
    sf_after_loop[pre];
}

func sf_root_of[s: ptr[symbol]] return[i64] {
    @unsafe {
        expr en = sf_find[s];
        if[en == 0] {
            return 0;
        };
        return deref[bitcast[en +% 8, rawptr], i64];
    };
}

func sf_apply_io[n: i64] {
    if[G_sf_level == 1 || G_sf_level == 2] {
        sf_effect_err[n, "performs I/O"];
    };
}

func sf_apply_take_swap[n: i64, ak: i64] {
    expr tr = sf_root[apply_args[n]];
    if[tr != 0 && sf_is_noescape_param[tr] == 1] {
        zork_symbol[cstr_at[as_sym[tr].name], as_sym[tr].len];
        zork_what["take / swap"];
        sem_err[
            "S019",
            n,
            msg_name[
                "Exclusivity violation: take / swap through '",
                as_sym[tr].name,
                as_sym[tr].len,
                "', a noescape parameter (it needs inout or own)",
            ],
        ];
    };
    if[ak == AK_SWAP] {
        sf_consume[node_next[node_b[n]]];
    };
    if[tr != 0] {
        sf_invalidate[tr];
    };
}

func sf_apply_values[n: i64] {
    mut va: i64 = apply_args[n];
    limit[va != 0] {
        mut vv: i64 = va;
        if[node_kind[va] == N_NAMEDARG] {
            set vv = namedarg_value[va];
        };
        sf_consume[vv];
        set va = node_next[va];
    };
}

// drop[c]: c must be owned: a binding (moved: a second drop, or a call
// after it, is S017), an own result, or swap's old value of an own field
func sf_apply_drop[n: i64] {
    expr a = apply_args[n];
    expr s = sf_own_ident[a];
    if[s == 0 && sf_expr_own[a] == 1] {
        // an owned temporary: an own result, or the old value of an own
        // field taken out with swap (a stored closure being replaced)
        return;
    };
    if[s == 0] {
        zork_what["argument"];
        sem_err[
            "S020",
            a,
            "drop needs an owned closure binding (own closure[...], from a closure literal or an own result): only its owner may free its environment",
        ];
        return;
    };
    sf_move[s];
}

// may expression v be the source of an own closure? a closure literal (a
// fresh environment), an owned binding (moved) or an own result
export func sf_own_closure_source[v: i64] return[i64] {
    if[v == 0] {
        return 1;
    };
    expr k = node_kind[v];
    if[k == N_CLOSURE] {
        return 1;
    };
    if[k == N_AS] {
        return sf_own_closure_source[node_a[v]];
    };
    return sf_expr_own[v];
}

// S020 unless v may become an own closure (a closure that is not its
// owner's would be freed by drop while others still hold it)
export func sf_check_own_closure[v: i64, ty: i64] {
    if[ty == 0 || as_ty[ty].kind != TY_CLOSURE || sf_own_closure_source[v] == 1] {
        return;
    };
    zork_what["value"];
    sem_err[
        "S020",
        v,
        "an own closure comes from a closure literal, another owned closure (moved), or a function returning one; this closure has other holders",
    ];
}

func sf_apply_effects[n: i64, ak: i64] {
    if[ak == AK_CALL] {
        sf_check_call[n];
        sf_effect_call[n];
    } elif[ak == AK_OUT || ak == AK_PRINT || ak == AK_IN || ak == AK_SCAN] {
        sf_apply_io[n];
    } elif[ak == AK_TAKE || ak == AK_SWAP] {
        sf_apply_take_swap[n, ak];
    } elif[ak == AK_DROP] {
        sf_apply_drop[n];
    } elif[ak == AK_VARIANT || ak == AK_INSTANCE] {
        sf_apply_values[n];
    };
}

func sf_apply_node[n: i64] {
    expr ak     = node_f[n];
    expr callee = apply_callee[n];
    if[ak == AK_INDEX || ak == AK_SLICE || ak == AK_LEN] {
        sf_node[callee];
    } elif[ak == AK_CALL && callee != 0 && node_kind[callee] != N_IDENT] {
        sf_node[callee];
    } elif[ak == AK_CALL && callee != 0 && sf_is_frame_sym[as_sym[node_e[callee]]] == 1] {
        // calling a closure held in a local: a use of that binding (S017
        // after it was moved or dropped)
        sf_use[callee];
    };
    sf_list[apply_args[n]];
    sf_apply_effects[n, ak];
}

export func sf_node[n: i64] {
    if[n == 0] {
        return;
    };
    expr k = node_kind[n];
    if[k == N_IDENT] {
        sf_use[n];
        sf_effect_read[n];
        return;
    };
    if[k == N_BLOCK] {
        sf_list[block_statements[n]];
        return;
    };
    if[k == N_BIND] {
        sf_bind[n];
        return;
    };
    if[k == N_SET || k == N_ASSIGN] {
        sf_set[n];
        return;
    };
    if[k == N_RETURN] {
        sf_node[return_value[n]];
        if[G_sf_ret_own == 1] {
            sf_check_own_closure[return_value[n], G_sf_ret];
        };
        sf_return[return_value[n]];
        sf_consume[return_value[n]];
        return;
    };
    if[k == N_IF] {
        sf_if[n];
        return;
    };
    if[k == N_GUARD] {
        sf_guard[n];
        return;
    };
    if[k == N_LIMIT] {
        sf_node[limit_init[n]];
        sf_loop[limit_cond[n], limit_body[n], limit_step[n]];
        return;
    };
    if[k == N_OVER] {
        sf_node[over_from[n]];
        sf_node[over_to[n]];
        sf_node[over_step[n]];
        sf_loop[0, over_body[n], 0];
        return;
    };
    if[k == N_MATCH] {
        sf_match[n];
        return;
    };
    if[k == N_CLOSURE] {
        sf_closure[n];
        return;
    };
    if[k == N_HANDLE] {
        sf_handle[n];
        return;
    };
    if[k == N_EXPRSTMT || k == N_DEFER || k == N_ADDR || k == N_DEREF || k == N_AS || k == N_TRY || k == N_BLOCKEXPR] {
        sf_node[node_a[n]];
        return;
    };
    if[k == N_MEMBER] {
        if[node_f[n] == AK_FIELD || node_f[n] == AK_LEN || node_f[n] == AK_TAG || node_f[n] == AK_OPCALL] {
            sf_node[member_object[n]];
        };
        return;
    };
    if[k == N_UNARY] {
        sf_node[unary_operand[n]];
        return;
    };
    if[k == N_BINARY] {
        sf_node[binary_lhs[n]];
        sf_node[binary_rhs[n]];
        return;
    };
    if[k == N_CATCH] {
        sf_node[catch_operand[n]];
        return;
    };
    if[k == N_TUPLE || k == N_ARRAYLIT] {
        sf_list[arraylit_elements[n]];
        mut te: i64 = arraylit_elements[n];
        limit[te != 0] {
            sf_consume[te];
            set te = node_next[te];
        };
        return;
    };
    if[k == N_NAMEDARG] {
        sf_node[namedarg_value[n]];
        return;
    };
    if[k == N_APPLY] {
        sf_apply_node[n];
        return;
    };
}

// check one function (N_FUNC / N_OPDECL) after its body was type-checked
export func safety_check_fn[fn: i64] {
    @unsafe {
        if[G_sf_tab == 0] {
            fe_perm_begin[];
            set G_sf_tab = fe_alloc[4096 *% 32];
            fe_perm_end[];
            set G_sf_cap = 4096;
        };
        set G_sf_n = 0;
        set G_sf_gen += 1;
        if[G_sf_trail == 0] {
            fe_perm_begin[];
            set G_sf_trail = fe_alloc[4096 *% 16];
            fe_perm_end[];
            set G_sf_trailcap = 4096;
        };
        sem_once_begin[];
        set G_sf_put_min = 0;
        set G_sf_ntrail  = 0;
        set G_sf_fn      = fn;
        set G_sf_ret     = node_ty[fn];
        set G_sf_ret_own = sf_type_own[node_d[fn]];
        set G_sf_single  = 0;
        set G_sf_level   = sf_level_of[fn];
        // parameters: a noescape pointer parameter is a root of its own
        mut count: i64 = 0;
        mut p: i64     = func_params[fn];
        limit[p != 0] {
            expr ps = node_e[p];
            if[ps != 0] {
                sf_entry[as_sym[ps]];
                if[sf_param_counts[p] == 1] {
                    sf_put[as_sym[ps], ps];
                    set count += 1;
                    set G_sf_single = ps;
                };
                if[sf_type_own[node_c[p]] == 1] {
                    sf_set_flag[as_sym[ps], SF_OWN];
                };
            };
            set p = node_next[p];
        };
        if[count != 1] {
            set G_sf_single = 0;
        };
        // return[T from a, b] replaces the single-source elision
        set G_sf_nfrom = 0;
        expr fnames    = sf_from_names[fn];
        if[fnames != 0] {
            set G_sf_single = 0;
            if[G_sf_from == 0] {
                fe_perm_begin[];
                set G_sf_from = fe_alloc[64 *% 8];
                fe_perm_end[];
            };
            mut x: i64 = fnames;
            limit[x != 0] {
                mut found: i64 = 0;
                mut q: i64     = func_params[fn];
                limit[q != 0] {
                    if[ident_name_len[x] == param_name_len[q] && mem_eq[ident_name[x], ident_name_len[x], param_name[q], param_name_len[q]] == 1] {
                        set found = 1;
                        if[(sf_param_counts[q] == 1 || sf_is_ref_node[q] == 1) && node_e[q] != 0 && G_sf_nfrom < 64] {
                            set deref[bitcast[G_sf_from +% G_sf_nfrom *% 8, rawptr], i64] = node_e[q];
                            set G_sf_nfrom += 1;
                        } else {
                            zork_symbol[cstr_at[ident_name[x]], ident_name_len[x]];
                            sem_err[
                                "S012",
                                x,
                                msg_name[
                                    "return[... from ...] names '",
                                    ident_name[x],
                                    ident_name_len[x],
                                    "', which is not a pointer-bearing noescape or view parameter, nor a store",
                                ],
                            ];
                        };
                    };
                    set q = node_next[q];
                };
                if[found == 0] {
                    zork_symbol[cstr_at[ident_name[x]], ident_name_len[x]];
                    sem_err[
                        "S012",
                        x,
                        msg_name[
                            "return[... from ...] names '",
                            ident_name[x],
                            ident_name_len[x],
                            "', which is not a parameter of this function",
                        ],
                    ];
                };
                set x = node_next[x];
            };
        };
        expr body = func_body[fn];
        if[body != 0 && node_kind[body] == N_BLOCK] {
            sf_list[block_statements[body]];
        };
        sem_once_end[];
    };
}

// ── effect levels (book 17.9.1) ─────────────────────────────────────────

export func sf_level_of[fn: i64] return[i64] {
    if[fn == 0] {
        return 0;
    };
    expr f = node_flags[fn];
    // unsafe is a memory capability, isolated an effect: `isolated unsafe`
    // keeps its isolation guarantees while gaining raw pointers
    if[(f & F_UNSAFE) != 0 && (f & F_ISOLATED) == 0] {
        return 4;
    };
    if[(f & F_PURE) != 0] {
        return 1;
    };
    if[(f & F_READONLY) != 0] {
        return 2;
    };
    if[(f & F_ISOLATED) != 0] {
        return 3;
    };
    return 0;
}

export func sf_level_name[l: i64] return[cstr] {
    if[l == 1] {
        return "pure";
    };
    if[l == 2] {
        return "readonly";
    };
    return "isolated";
}

export func sf_effect_err[n: i64, what_text: cstr] {
    expr b = buf_new[96];
    buf_cstr[b, "A "];
    buf_cstr[b, sf_level_name[G_sf_level]];
    buf_cstr[b, " function cannot do this: it "];
    buf_cstr[b, what_text];
    zork_ref["17.9.1"];
    zork_what["function body"];
    sem_err["S054", n, cstr_at[buf_cstr_copy[b]]];
}

// writes: pure and readonly change only their own locals; isolated
// leaves mutable globals alone
export func sf_effect_write[n: i64, place: i64] {
    if[G_sf_level == 0 || G_sf_level == 4] {
        return;
    };
    expr pk = sf_place_kind[place];
    if[G_sf_level == 3] {
        if[pk == 1] {
            sf_effect_err[n, "writes a mutable global"];
        };
        return;
    };
    expr ps = sf_place_sym[place];
    if[pk != 0 || ps == 0 || as_sym[ps].kind != SK_LOCAL] {
        sf_effect_err[n, "writes memory other than its own locals"];
    };
}

// a global whose type is a store[sync]: atomic cells whose only access is
// through their own (atomic) operations, so isolated code may use it
export func sf_sync_global[s: ptr[symbol]] return[i64] {
    expr t = ty_h[s.ty];
    if[t == 0 || as_ty[t].kind != TY_STORE] {
        return 0;
    };
    expr st = as_ty[t].c;
    if[st == 0 || node_kind[st] != N_STORE || node_d[st] == 0 || node_kind[node_d[st]] != N_IDENT] {
        return 0;
    };
    return range_is[node_a[node_d[st]], node_b[node_d[st]], "sync"];
}

// reads: pure and isolated code does not read mutable globals (a sync global is exempt)
export func sf_effect_read[n: i64] {
    if[G_sf_level != 1 && G_sf_level != 3] {
        return;
    };
    expr s = node_binding[n];
    if[sym_some[s] && s.kind == SK_GLOBAL && (s.flags & SF_MUT) != 0 && sf_sync_global[s] == 0] {
        sf_effect_err[n, "reads a mutable global"];
    };
}

// calls: only functions of a compatible level
export func sf_effect_call[n: i64] {
    if[G_sf_level == 0 || G_sf_level == 4] {
        return;
    };
    expr d = sf_callee_decl[n];
    if[d == 0] {
        // a call through a function pointer: its type carries the level
        expr pc     = apply_callee[n];
        mut pt: i64 = 0;
        if[pc != 0] {
            set pt = node_ty[pc];
        };
        if[pt != 0 && as_ty[pt].kind == TY_FUNC] {
            expr pe = as_ty[pt].tag;
            if[pe == 1 || (pe == 3 && G_sf_level == 3)] {
                return;
            };
        };
        sf_effect_err[n, "calls a function whose effects are unknown"];
        return;
    };
    expr f      = node_flags[d];
    mut ok: i64 = 0;
    if[(f & F_PURE) != 0 && (f & F_FOREIGN) == 0] {
        set ok = 1;
    } elif[G_sf_level == 2 && (f & F_READONLY) != 0] {
        set ok = 1;
    } elif[G_sf_level == 3 && (f & F_ISOLATED) != 0] {
        set ok = 1;
    };
    if[ok == 0] {
        sf_effect_err[
            n,
            msg_name["calls '", node_a[d], node_b[d], "', which is not of a compatible level"],
        ];
    };
}

// the root of the pointer a store goes through: deref[p].f, p[i], p.f
export func sf_store_root[n: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    expr k = node_kind[n];
    if[k == N_DEREF] {
        return sf_prov[deref_operand[n]];
    };
    if[k == N_MEMBER] {
        expr ot = sf_ty[member_object[n]];
        if[ot != 0 && as_ty[ot].kind == TY_PTR] {
            return sf_prov[member_object[n]];
        };
        return sf_store_root[member_object[n]];
    };
    if[k == N_APPLY && node_f[n] == AK_INDEX] {
        expr bt = sf_ty[apply_callee[n]];
        if[bt != 0 && as_ty[bt].kind == TY_ARRAY] {
            return sf_store_root[apply_callee[n]];
        };
        return sf_prov[apply_callee[n]];
    };
    return 0;
}
