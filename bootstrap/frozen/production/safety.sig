// compiler/production/safety.sig — memory-safety analysis (book ch. 5): pointer
// provenance (5.8), the escape invariants S012-S015 (5.9) with S064 for
// closures that borrow (13.16.4), owned values S017/S020 (5.10),
// invalidation and exclusivity S018/S019 (5.11), and definite
// initialization S023 (5.14). Each function is checked on its own, in one
// pass over its typed body.
//
// A provenance is a root: the local or parameter binding a scoped pointer
// is valid under, or 0 for a static (unscoped) value. Bindings remember the
// root of what they hold; a binding once given a scoped value stays scoped
// (the analysis may report a binding that later holds only static values).
//
// Ownership is a compile-time qualifier (5.10): resolve_type drops `own`,
// so it is read here from the declarations' type nodes.

declare op[safety_abi] = @asm {
section .bss
alignb 8
ffi_align_slot resq 1
section .text
};

expr[G_sf_tab] = 0;    // [binding, root, flags, scratch] entries for the current function
expr[G_sf_n] = 0;
expr[G_sf_trail] = 0;  // [entry index, previous flags]: every flag change, for sf_rewind
expr[G_sf_ntrail] = 0;
expr[G_sf_trailcap] = 0;
expr[G_sf_stamp] = 0;  // tags an entry's scratch word as belonging to one sf_merge
expr[G_sf_gen] = 0;   // bumped per function: stale SSFIDX values are ignored
expr[G_sf_cap] = 0;
expr[G_sf_fn] = 0;     // the function being checked
expr[G_sf_ret] = 0;    // its return type
expr[G_sf_single] = 0; // its one noescape pointer parameter, if exactly one
expr[G_sf_level] = 0;  // effect level (book 17.9.1): 0 stateful, 1 pure,
                       // 2 readonly, 3 isolated, 4 unsafe

// does a value of type t carry an address (book 5.8)?
declare func[sf_bearing(t[ptr])] return[int] {
    if[t == 0] {
        return 0;
    };
    expr[k] = qword[t];
    if[k == TY_PTR || k == TY_RAWPTR || k == TY_SLICE || k == TY_STR || k == TY_CSTR || k == TY_CLOSURE || k == TY_ANY] {
        return 1;
    };
    if[k == TY_ARRAY] {
        return sf_bearing[qword[t + TA]];
    };
    if[k == TY_STORE || k == TY_UNION || k == TY_TUPLE] {
        return 1;
    };
    return 0;
}

// a view type: implicitly noescape as a parameter (book 5.9.1)
declare func[sf_is_view(t[ptr])] return[int] {
    if[t != 0 && (qword[t] == TY_STR || qword[t] == TY_SLICE || qword[t] == TY_ANY)] {
        return 1;
    };
    return 0;
}

// may parameter p (an N_PARAM, or 0 when unknown) of type t receive a
// scoped pointer? noescape / inout, views, and aggregates the ABI passes
// by reference
declare func[sf_param_ok(p[ptr], t[ptr])] return[int] {
    if[p != 0 && (qword[p + ND] == KW_NOESCAPE || qword[p + ND] == KW_INOUT)] {
        return 1;
    };
    if[p != 0 && sf_type_own[qword[p + NC]] == 1] {
        // an own parameter takes the owned value: a move, not an escape
        return 1;
    };
    if[t == 0] {
        return 1;
    };
    expr[k] = qword[t];
    if[k == TY_STR || k == TY_SLICE || k == TY_STORE || k == TY_ARRAY || k == TY_UNION || k == TY_TUPLE || k == TY_ANY] {
        return 1;
    };
    return 0;
}

// a pointer-bearing noescape parameter: the candidates of the
// single-source rule
declare func[sf_param_counts(p[ptr])] return[int] {
    expr[t] = qword[p + NTY];
    if[sf_bearing[t] == 0] {
        return 0;
    };
    if[qword[p + ND] == KW_NOESCAPE || qword[p + ND] == KW_INOUT] {
        return 1;
    };
    if[sf_type_own[qword[p + NC]] == 1] {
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
const[int][SF_OWN] = 1;        // holds an owned value
const[int][SF_MOVED] = 2;      // its owned value was moved out (S017)
const[int][SF_DEAD] = 4;       // its root was invalidated (S018)
const[int][SF_UNINIT] = 8;     // declared without a value, not zero-valid
const[int][SF_ASSIGNED] = 16;  // ... and since assigned on every path
const[int][SF_REPORTED] = 32;  // one diagnostic per binding

// the entry of binding s (0 when it is not tracked)
declare func[sf_find(s[ptr])] return[ptr] {
    if[s == 0 || qword[s + SSFGEN] != G_sf_gen] {
        return 0;
    };
    return G_sf_tab + qword[s + SSFIDX] * 32;
}

// the entry of binding s, created when missing
declare func[sf_entry(s[ptr])] return[ptr] {
    expr[en] = sf_find[s];
    if[en != 0 || s == 0] {
        return en;
    };
    if[G_sf_n >= G_sf_cap] {
        op set[G_sf_tab] = fe_grow[G_sf_tab, G_sf_cap * 32];
        op set[G_sf_cap] = G_sf_cap * 2;
    };
    expr[ne] = G_sf_tab + G_sf_n * 32;
    op set[qword[s + SSFGEN]] = G_sf_gen;
    op set[qword[s + SSFIDX]] = G_sf_n;
    op set[qword[ne]] = s;
    op set[qword[ne + 8]] = 0;
    op set[qword[ne + 16]] = 0;
    op set[qword[ne + 24]] = 0;
    op set[G_sf_n] += 1;
    return ne;
}

declare func[sf_get(s[ptr])] return[ptr] {
    expr[en] = sf_find[s];
    if[en == 0] {
        return 0;
    };
    return qword[en + 8];
}

declare func[sf_put(s[ptr], root[ptr])] return[void] {
    expr[en] = sf_entry[s];
    if[en != 0 && root != 0 && qword[en + 8] != root] {
        op set[qword[en + 8]] = root;
        // remember the entry under its root for sf_invalidate; a cell
        // left behind by a later sf_put is skipped there
        expr[c] = fe_alloc[16];
        op set[qword[c]] = (en - G_sf_tab) / 32;
        if[qword[root + SSFDGEN] == G_sf_gen] {
            op set[qword[c + 8]] = qword[root + SSFDEP];
        };
        op set[qword[root + SSFDGEN]] = G_sf_gen;
        op set[qword[root + SSFDEP]] = c;
    };
}

declare func[sf_flags(s[ptr])] return[int] {
    expr[en] = sf_find[s];
    if[en == 0] {
        return 0;
    };
    return qword[en + 16];
}

declare func[sf_set_flag(s[ptr], f[int])] return[void] {
    expr[en] = sf_entry[s];
    if[en != 0] {
        eval sf_wflags[en, qword[en + 16] | f];
    };
}

declare func[sf_clear_flag(s[ptr], f[int])] return[void] {
    expr[en] = sf_find[s];
    if[en != 0] {
        eval sf_wflags[en, qword[en + 16] & (0 - 1 - f)];
    };
}

// a local or parameter of this function (not a capture, not a global)
declare func[sf_is_frame_sym(s[ptr])] return[int] {
    if[s == 0] {
        return 0;
    };
    if[(qword[s] == SK_LOCAL || qword[s] == SK_PARAM) && (qword[s + SFLAGS] & SF_CAPTURE) == 0] {
        return 1;
    };
    return 0;
}

// ── provenance ──────────────────────────────────────────────────────────

declare func[sf_ty(n[ptr])] return[ptr] {
    if[n == 0] {
        return 0;
    };
    return qword[n + NTY];
}

// the root of the storage a place names (addr[place] is rooted there)
declare func[sf_root(n[ptr])] return[ptr] {
    if[n == 0] {
        return 0;
    };
    expr[k] = qword[n];
    if[k == N_IDENT] {
        expr[s] = qword[n + NE];
        if[sf_is_frame_sym[s] == 1] {
            return s;
        };
        return 0;
    };
    if[k == N_MEMBER && qword[n + NF] == AK_FIELD] {
        expr[ot] = sf_ty[qword[n + NA]];
        if[ot != 0 && qword[ot] == TY_PTR] {
            return sf_through[qword[n + NA]];
        };
        return sf_root[qword[n + NA]];
    };
    if[k == N_APPLY && qword[n + NF] == AK_INDEX] {
        expr[bt] = sf_ty[qword[n + NA]];
        if[bt != 0 && qword[bt] == TY_ARRAY] {
            return sf_root[qword[n + NA]];
        };
        return sf_through[qword[n + NA]];
    };
    if[k == N_DEREF] {
        return sf_through[qword[n + NA]];
    };
    if[k == N_EVALEXPR] {
        return sf_root[qword[n + NA]];
    };
    return 0;
}

// the root of memory reached through pointer value n: an owned binding
// lends a borrow rooted at itself (book 5.10), anything else its provenance
declare func[sf_through(n[ptr])] return[ptr] {
    if[n != 0 && qword[n] == N_IDENT && (sf_flags[qword[n + NE]] & SF_OWN) != 0] {
        return qword[n + NE];
    };
    return sf_prov[n];
}

// the provenance of a value flowing into a slot of type dst: an array
// viewed as a slice or pointer is the address of its storage
declare func[sf_prov_as(n[ptr], dst[ptr])] return[ptr] {
    expr[t] = sf_ty[n];
    if[t != 0 && dst != 0 && qword[t] == TY_ARRAY && (qword[dst] == TY_SLICE || qword[dst] == TY_PTR || qword[dst] == TY_RAWPTR)] {
        return sf_root[n];
    };
    if[t != 0 && dst != 0 && qword[dst] == TY_ANY && qword[t] != TY_ANY] {
        // an any of a local points at the local (book 5.5)
        expr[ar] = sf_root[n];
        if[ar != 0] {
            return ar;
        };
    };
    return sf_prov[n];
}

// the first scoped provenance in an argument / element list
declare func[sf_join(first[ptr])] return[ptr] {
    mut expr[x] = first;
    limit[][x != 0][] {
        mut expr[v] = x;
        if[qword[x] == N_NAMEDARG] {
            op set[v] = qword[x + NC];
        };
        expr[r] = sf_prov[v];
        if[r != 0] {
            return r;
        };
        op set[x] = qword[x + NNEXT];
    };
    return 0;
}

// the provenance of an r-value (0: static or not pointer-bearing)
declare func[sf_prov(n[ptr])] return[ptr] {
    if[n == 0] {
        return 0;
    };
    if[qword[n + NTY] != 0 && sf_bearing[qword[n + NTY]] == 0] {
        // a value without an address has no provenance
        return 0;
    };
    expr[k] = qword[n];
    if[k == N_ADDR] {
        return sf_root[qword[n + NA]];
    };
    if[k == N_IDENT] {
        expr[s] = qword[n + NE];
        if[sf_is_frame_sym[s] == 1] {
            return sf_get[s];
        };
        return 0;
    };
    if[k == N_MEMBER] {
        if[qword[n + NF] == AK_FIELD] {
            expr[mot] = sf_ty[qword[n + NA]];
            if[mot != 0 && qword[mot] == TY_PTR] {
                return sf_through[qword[n + NA]];
            };
            return sf_prov[qword[n + NA]];
        };
        return 0;
    };
    if[k == N_DEREF] {
        return sf_through[qword[n + NA]];
    };
    if[k == N_AS || k == N_EVALEXPR || k == N_TRY] {
        return sf_prov[qword[n + NA]];
    };
    if[k == N_TUPLE || k == N_ARRAYLIT] {
        return sf_join[qword[n + NA]];
    };
    if[k == N_NAMEDARG] {
        return sf_prov[qword[n + NC]];
    };
    if[k == N_CLOSURE] {
        return sf_closure_root[n];
    };
    if[k == N_APPLY] {
        expr[ak] = qword[n + NF];
        if[ak == AK_SLICE] {
            expr[bt] = sf_ty[qword[n + NA]];
            if[bt != 0 && qword[bt] == TY_ARRAY] {
                return sf_root[qword[n + NA]];
            };
            return sf_through[qword[n + NA]];
        };
        if[ak == AK_INDEX] {
            return sf_through[qword[n + NA]];
        };
        if[ak == AK_CALL] {
            return sf_call_result[n];
        };
        if[ak == AK_VARIANT || ak == AK_INSTANCE] {
            return sf_join[qword[n + NB]];
        };
        return 0;
    };
    return 0;
}

// a closure is scoped by what it borrows, or by the scoped values it copies
declare func[sf_closure_root(n[ptr])] return[ptr] {
    mut expr[c] = qword[n + NA];
    limit[][c != 0][] {
        mut expr[src] = c;
        if[qword[c] == N_APPLY] {
            op set[src] = qword[c + NB];
        };
        if[src != 0 && qword[src] == N_IDENT] {
            expr[s] = qword[src + NE];
            if[qword[c + ND] == 1 && sf_is_frame_sym[s] == 1] {
                return s;
            };
            expr[r] = sf_prov[src];
            if[r != 0] {
                return r;
            };
        };
        op set[c] = qword[c + NNEXT];
    };
    return 0;
}

// ── calls ───────────────────────────────────────────────────────────────

// the parameter list (N_PARAM nodes) of a call's callee, or 0
declare func[sf_callee_params(n[ptr])] return[ptr] {
    expr[callee] = qword[n + NA];
    if[callee == 0] {
        return 0;
    };
    expr[ck] = qword[callee];
    mut expr[cok] = 0;
    if[ck == N_IDENT || ck == N_MEMBER] {
        op set[cok] = 1;
    };
    if[ck == N_APPLY && qword[callee + NF] == AK_FUNCREF] {
        // f[T][args]: the instantiated function sits on the inner apply
        op set[cok] = 1;
    };
    if[cok == 0] {
        return 0;
    };
    expr[s] = qword[callee + NE];
    if[s == 0 || (qword[s] != SK_FUNC && qword[s] != SK_OP)] {
        return 0;
    };
    expr[d] = qword[s + SDECL];
    if[d == 0 || (qword[d] != N_FUNC && qword[d] != N_OPDECL)] {
        return 0;
    };
    if[(qword[n + NFLAGS] & F_RAW) != 0 && qword[d + NC] != 0] {
        // Store.op[args] on a namespace store: self is not an argument
        return qword[qword[d + NC] + NNEXT];
    };
    return qword[d + NC];
}

// is the call's first parameter the implicit instance (inst.op[args])?
declare func[sf_has_self(n[ptr])] return[int] {
    expr[callee] = qword[n + NA];
    if[qword[callee] == N_MEMBER && qword[callee + NF] == AK_OPCALL] {
        return 1;
    };
    return 0;
}

// S015 / S064: each argument against its parameter; then S019 and the
// call's moves (own parameters) and invalidations (inout parameters)
declare func[sf_check_call(n[ptr])] return[void] {
    eval sf_check_escapes[n];
    eval sf_call_effects[n];
}

declare func[sf_check_escapes(n[ptr])] return[void] {
    mut expr[p] = sf_callee_params[n];
    if[sf_has_self[n] == 1 && p != 0] {
        expr[obj] = qword[qword[n + NA] + NA];
        expr[st] = qword[p + NTY];
        mut expr[r] = sf_prov[obj];
        if[st != 0 && qword[st] == TY_PTR] {
            op set[r] = sf_root[obj];
        };
        if[r != 0 && sf_param_ok[p, st] == 0] {
            eval sf_escape_arg[obj, r];
        };
        op set[p] = qword[p + NNEXT];
    };
    mut expr[a] = qword[n + NB];
    limit[][a != 0][] {
        mut expr[v] = a;
        if[qword[a] == N_NAMEDARG] {
            op set[v] = qword[a + NC];
        };
        mut expr[pt] = 0;
        if[p != 0] {
            op set[pt] = qword[p + NTY];
        };
        if[p == 0 && sf_bearing[sf_ty[v]] == 1 && sf_param_ok[0, sf_ty[v]] == 0] {
            // an indirect call: the parameter cannot be noescape
            op set[pt] = sf_ty[v];
        };
        expr[r] = sf_prov_as[v, pt];
        if[r != 0 && sf_param_ok[p, pt] == 0] {
            eval sf_escape_arg[v, r];
        };
        if[p != 0] {
            op set[p] = qword[p + NNEXT];
        };
        op set[a] = qword[a + NNEXT];
    };
}

declare func[sf_escape_arg(v[ptr], root[ptr])] return[void] {
    expr[t] = sf_ty[v];
    if[t != 0 && qword[t] == TY_CLOSURE] {
        eval sem_err["S064", v, msg_name["This closure borrows '", qword[root + SNAME], qword[root + SLEN], "' and cannot be passed to a parameter that is not noescape"]];
        return;
    };
    eval sem_err["S015", v, msg_name["Scoped pointer escape: a pointer rooted at '", qword[root + SNAME], qword[root + SLEN], "' passed to a parameter that is neither noescape nor inout"]];
}

// the single-source rule (book 5.9.1): a callee with exactly one
// pointer-bearing noescape parameter returns a value rooted at that
// argument's root; any other callee returns a static value
declare func[sf_call_result(n[ptr])] return[ptr] {
    if[sf_bearing[qword[n + NTY]] == 0] {
        return 0;
    };
    expr[params] = sf_callee_params[n];
    if[params == 0] {
        return 0;
    };
    expr[fcallee] = qword[n + NA];
    if[fcallee != 0 && (qword[fcallee] == N_IDENT || qword[fcallee] == N_MEMBER) && qword[fcallee + NE] != 0 && qword[qword[fcallee + NE]] == SK_FUNC && qword[qword[fcallee + NE] + SDECL] != 0 && (qword[qword[qword[fcallee + NE] + SDECL] + NFLAGS] & F_FOREIGN) != 0] {
        // a foreign result has unknown provenance (book 26.4.3, 26.9)
        return 0;
    };
    mut expr[count] = 0;
    mut expr[which] = 0 - 1;
    mut expr[idx] = 0;
    mut expr[p] = params;
    limit[][p != 0][] {
        if[sf_param_counts[p] == 1] {
            op set[count] += 1;
            op set[which] = idx;
        };
        op set[idx] += 1;
        op set[p] = qword[p + NNEXT];
    };
    if[count != 1] {
        return 0;
    };
    // the matching argument (the instance is argument 0 of an op call)
    mut expr[i] = 0;
    op set[p] = params;
    if[sf_has_self[n] == 1] {
        if[which == 0] {
            expr[obj] = qword[qword[n + NA] + NA];
            if[qword[p + NTY] != 0 && qword[qword[p + NTY]] == TY_PTR] {
                return sf_root[obj];
            };
            return sf_prov[obj];
        };
        op set[i] = 1;
        op set[p] = qword[p + NNEXT];
    };
    mut expr[a] = qword[n + NB];
    limit[][a != 0 && p != 0][] {
        if[i == which] {
            mut expr[v] = a;
            if[qword[a] == N_NAMEDARG] {
                op set[v] = qword[a + NC];
            };
            return sf_prov_as[v, qword[p + NTY]];
        };
        op set[i] += 1;
        op set[p] = qword[p + NNEXT];
        op set[a] = qword[a + NNEXT];
    };
    return 0;
}

// ── places ──────────────────────────────────────────────────────────────

// where a place's storage lives: 0 this frame, 1 global, 2 behind a pointer
declare func[sf_place_kind(n[ptr])] return[int] {
    if[n == 0] {
        return 0;
    };
    expr[k] = qword[n];
    if[k == N_IDENT] {
        expr[s] = qword[n + NE];
        if[s == 0] {
            return 0;
        };
        if[qword[s] == SK_GLOBAL] {
            return 1;
        };
        if[(qword[s + SFLAGS] & SF_CAPTURE) != 0 && qword[s + SID] == 0 - 1] {
            return 2;
        };
        return 0;
    };
    if[k == N_MEMBER] {
        if[qword[n + NF] == AK_MODREF] {
            return 1;
        };
        expr[ot] = sf_ty[qword[n + NA]];
        if[ot != 0 && qword[ot] == TY_PTR] {
            return 2;
        };
        return sf_place_kind[qword[n + NA]];
    };
    if[k == N_APPLY && qword[n + NF] == AK_INDEX] {
        expr[bt] = sf_ty[qword[n + NA]];
        if[bt != 0 && qword[bt] == TY_ARRAY] {
            return sf_place_kind[qword[n + NA]];
        };
        return 2;
    };
    if[k == N_DEREF] {
        return 2;
    };
    return 0;
}

// the frame binding a local place belongs to
declare func[sf_place_sym(n[ptr])] return[ptr] {
    if[n == 0] {
        return 0;
    };
    expr[k] = qword[n];
    if[k == N_IDENT] {
        expr[s] = qword[n + NE];
        if[sf_is_frame_sym[s] == 1] {
            return s;
        };
        return 0;
    };
    if[k == N_MEMBER || (k == N_APPLY && qword[n + NF] == AK_INDEX)] {
        return sf_place_sym[qword[n + NA]];
    };
    return 0;
}

// set place = value: S013 into a global, S014 through a pointer
declare func[sf_store(place[ptr], value[ptr])] return[void] {
    expr[r] = sf_prov_as[value, sf_ty[place]];
    expr[pk] = sf_place_kind[place];
    if[r != 0 && pk == 2 && sf_store_root[place] == r && ty_is_region[qword[r + STYPE]] == 1] {
        // a region's memory may point into itself (book 5.12)
        return;
    };
    if[r != 0 && pk != 0] {
        expr[vt] = sf_ty[value];
        if[vt != 0 && qword[vt] == TY_CLOSURE] {
            eval sem_err["S064", value, msg_name["This closure borrows '", qword[r + SNAME], qword[r + SLEN], "' and cannot be stored outside its frame"]];
        } elif[pk == 1 && qword[r] == SK_PARAM] {
            // the caller's memory: valid for this call only, whatever the caller passes
            eval sem_err["S013", value, msg_name["Scoped pointer escape: the parameter '", qword[r + SNAME], qword[r + SLEN], "' points into the caller's memory, which a global outlives; copy what it points at instead"]];
        } elif[pk == 1] {
            eval sem_err["S013", value, msg_name["Scoped pointer escape: a pointer rooted at '", qword[r + SNAME], qword[r + SLEN], "' stored into a global"]];
        } else {
            eval sem_err["S014", value, msg_name["Scoped pointer escape: a pointer rooted at '", qword[r + SNAME], qword[r + SLEN], "' stored through a pointer"]];
        };
        return;
    };
    if[pk == 0] {
        eval sf_put[sf_place_sym[place], r];
    };
}

// return value: S012 unless rooted at the single noescape parameter
declare func[sf_return(v[ptr])] return[void] {
    if[v == 0 || sf_bearing[G_sf_ret] == 0] {
        return;
    };
    expr[r] = sf_prov_as[v, G_sf_ret];
    if[r == 0 || r == G_sf_single] {
        return;
    };
    expr[vt] = sf_ty[v];
    if[vt != 0 && qword[vt] == TY_CLOSURE] {
        eval sem_err["S064", v, msg_name["This closure borrows '", qword[r + SNAME], qword[r + SLEN], "' and cannot be returned"]];
        return;
    };
    eval sem_err["S012", v, msg_name["Scoped pointer escape: the returned pointer is rooted at '", qword[r + SNAME], qword[r + SLEN], "', which does not outlive this call"]];
}

// ── ownership (book 5.10) ───────────────────────────────────────────────

// does a type node say own (own T, own T | null, own T!E)?
declare func[sf_type_own(tn[ptr])] return[int] {
    if[tn == 0] {
        return 0;
    };
    expr[k] = qword[tn];
    if[k == N_UNARY && qword[tn + NA] == KW_OWN] {
        return 1;
    };
    if[k == N_TYPEUNION] {
        mut expr[m] = qword[tn + NA];
        limit[][m != 0][] {
            if[sf_type_own[m] == 1] {
                return 1;
            };
            op set[m] = qword[m + NNEXT];
        };
        return 0;
    };
    if[k == N_BINARY && qword[tn + NA] == T_BANG] {
        return sf_type_own[qword[tn + NB]];
    };
    return 0;
}

// the declaration node of a call's callee (N_FUNC / N_OPDECL), or 0
declare func[sf_callee_decl(n[ptr])] return[ptr] {
    mut expr[callee] = qword[n + NA];
    if[callee == 0] {
        return 0;
    };
    // (f[T][args]: sema leaves the instantiated function on the inner apply)
    mut expr[ok] = 0;
    if[qword[callee] == N_IDENT || qword[callee] == N_MEMBER] {
        op set[ok] = 1;
    };
    if[qword[callee] == N_APPLY && qword[callee + NF] == AK_FUNCREF] {
        op set[ok] = 1;
    };
    if[ok == 0] {
        return 0;
    };
    expr[s] = qword[callee + NE];
    if[s == 0 || (qword[s] != SK_FUNC && qword[s] != SK_OP)] {
        return 0;
    };
    expr[d] = qword[s + SDECL];
    if[d == 0 || (qword[d] != N_FUNC && qword[d] != N_OPDECL)] {
        return 0;
    };
    return d;
}

// does expression n produce an owned value?
declare func[sf_expr_own(n[ptr])] return[int] {
    if[n == 0] {
        return 0;
    };
    expr[k] = qword[n];
    if[k == N_IDENT] {
        if[(sf_flags[qword[n + NE]] & SF_OWN) != 0] {
            return 1;
        };
        return 0;
    };
    if[k == N_TRY || k == N_AS || k == N_EVALEXPR || k == N_CATCH] {
        return sf_expr_own[qword[n + NA]];
    };
    if[k == N_APPLY && qword[n + NF] == AK_CALL] {
        expr[d] = sf_callee_decl[n];
        if[d != 0 && sf_type_own[qword[d + ND]] == 1] {
            return 1;
        };
    };
    if[k == N_APPLY && (qword[n + NF] == AK_TAKE || qword[n + NF] == AK_SWAP)] {
        return sf_place_own[qword[n + NB]];
    };
    return 0;
}

// does a place in memory hold an owned value (a field declared own)?
declare func[sf_place_own(n[ptr])] return[int] {
    if[n != 0 && qword[n] == N_MEMBER && qword[n + NF] == AK_FIELD] {
        expr[fs] = qword[n + NE];
        if[fs != 0 && qword[fs + SDECL] != 0 && sf_type_own[qword[qword[fs + SDECL] + NC]] == 1] {
            return 1;
        };
    };
    return 0;
}

// an owned binding named directly: the source of a move
declare func[sf_own_ident(n[ptr])] return[ptr] {
    if[n != 0 && qword[n] == N_IDENT && sf_is_frame_sym[qword[n + NE]] == 1 && (sf_flags[qword[n + NE]] & SF_OWN) != 0] {
        return qword[n + NE];
    };
    return 0;
}

// moving out of binding s: it becomes unavailable, and so does every
// pointer borrowed through it (an invalidation event)
declare func[sf_move(s[ptr])] return[void] {
    if[s == 0] {
        return;
    };
    eval sf_set_flag[s, SF_MOVED];
    eval sf_invalidate[s];
}

// a value that moves when used here (init, assignment, own argument,
// return, instance field, variant payload)
declare func[sf_consume(v[ptr])] return[void] {
    if[sf_place_own[v] == 1] {
        eval sem_err["S020", v, "Moving an owned value out of memory needs take[...] or swap[...] (book 5.10)"];
        return;
    };
    eval sf_move[sf_own_ident[v]];
}

// ── invalidation (book 5.11) ────────────────────────────────────────────

declare func[sf_invalidate(root[ptr])] return[void] {
    if[qword[root + SSFDGEN] != G_sf_gen] {
        return;
    };
    mut expr[c] = qword[root + SSFDEP];
    limit[][c != 0][] {
        expr[en] = G_sf_tab + qword[c] * 32;
        if[qword[en + 8] == root && qword[en] != root] {
            eval sf_wflags[en, qword[en + 16] | SF_DEAD];
        };
        op set[c] = qword[c + 8];
    };
}

// the root an argument lends: an owned binding lends itself
declare func[sf_arg_root(v[ptr], pt[ptr])] return[ptr] {
    expr[os] = sf_own_ident[v];
    if[os != 0] {
        return os;
    };
    return sf_prov_as[v, pt];
}

// is binding s a parameter that only grants access (noescape or a view)?
declare func[sf_is_noescape_param(s[ptr])] return[int] {
    if[s == 0 || qword[s] != SK_PARAM] {
        return 0;
    };
    expr[pn] = qword[s + SDECL];
    if[pn == 0 || qword[pn] != N_PARAM] {
        return 0;
    };
    if[qword[pn + ND] == KW_NOESCAPE] {
        return 1;
    };
    if[sf_type_own[qword[pn + NC]] == 1] {
        // Ownership is transferred into this frame; it is not a noescape
        // borrow of the caller's storage, even when the resolved type is a
        // slice (which is otherwise an implicit view parameter). An explicit
        // noescape annotation above still takes precedence.
        return 0;
    };
    if[qword[pn + ND] == 0 && sf_is_view[qword[pn + NTY]] == 1] {
        return 1;
    };
    return 0;
}

// an upper bound on the entries sf_call_args writes for call n
declare func[sf_call_argc(n[ptr])] return[int] {
    mut expr[cnt] = 1;
    mut expr[a] = qword[n + NB];
    limit[][a != 0][] {
        op set[cnt] += 1;
        op set[a] = qword[a + NNEXT];
    };
    return cnt;
}

// the arguments of a call as an array of [value, N_PARAM] pairs; returns
// the count (the instance of an op call is argument 0); out holds at
// least sf_call_argc[n] entries
declare func[sf_call_args(n[ptr], out[ptr])] return[int] {
    mut expr[cnt] = 0;
    mut expr[p] = sf_callee_params[n];
    if[sf_has_self[n] == 1 && p != 0] {
        op set[qword[out]] = qword[qword[n + NA] + NA];
        op set[qword[out + 8]] = p;
        op set[cnt] = 1;
        op set[p] = qword[p + NNEXT];
    };
    mut expr[a] = qword[n + NB];
    limit[][a != 0][] {
        mut expr[v] = a;
        if[qword[a] == N_NAMEDARG] {
            op set[v] = qword[a + NC];
        };
        op set[qword[out + cnt * 16]] = v;
        op set[qword[out + cnt * 16 + 8]] = p;
        op set[cnt] += 1;
        if[p != 0] {
            op set[p] = qword[p + NNEXT];
        };
        op set[a] = qword[a + NNEXT];
    };
    return cnt;
}

// S019 before the call; moves into own parameters and invalidation by
// inout parameters after it
declare func[sf_call_effects(n[ptr])] return[void] {
    expr[args] = fe_alloc[sf_call_argc[n] * 16];
    expr[cnt] = sf_call_args[n, args];
    mut expr[i] = 0;
    limit[][i < cnt][i += 1] {
        expr[v] = qword[args + i * 16];
        expr[p] = qword[args + i * 16 + 8];
        if[p != 0 && qword[p + ND] == KW_INOUT] {
            expr[r] = sf_arg_root[v, qword[p + NTY]];
            if[r != 0] {
                if[sf_is_noescape_param[r] == 1] {
                    eval sem_err["S019", v, msg_name["Exclusivity violation: '", qword[r + SNAME], qword[r + SLEN], "' is a noescape parameter and cannot be lent inout"]];
                };
                mut expr[j] = 0;
                limit[][j < cnt][j += 1] {
                    if[j != i && sf_arg_root[qword[args + j * 16], 0] == r] {
                        eval sem_err["S019", v, msg_name["Exclusivity violation: this inout argument shares its root '", qword[r + SNAME], qword[r + SLEN], "' with another argument"]];
                        op set[j] = cnt;
                    };
                };
            };
        };
    };
    op set[i] = 0;
    limit[][i < cnt][i += 1] {
        expr[v] = qword[args + i * 16];
        expr[p] = qword[args + i * 16 + 8];
        if[p != 0 && sf_type_own[qword[p + NC]] == 1] {
            eval sf_consume[v];
        } elif[p != 0 && qword[p + ND] == KW_INOUT] {
            expr[r] = sf_arg_root[v, qword[p + NTY]];
            if[r != 0] {
                eval sf_invalidate[r];
            };
        };
    };
}

// ── initialization (book 5.14) ──────────────────────────────────────────

// is the all-zero bit pattern a value of type t?
declare func[sf_zero_valid(t[ptr])] return[int] {
    if[t == 0] {
        return 1;
    };
    expr[k] = qword[t];
    if[k == TY_PTR || k == TY_FUNC || k == TY_CLOSURE] {
        return 0;
    };
    if[k == TY_ARRAY] {
        return sf_zero_valid[qword[t + TA]];
    };
    if[k == TY_STORE] {
        expr[sd] = qword[t + TC];
        if[sd == 0] {
            return 1;
        };
        mut expr[m] = qword[sd + NC];
        limit[][m != 0][] {
            if[qword[m] == N_FIELD && sf_zero_valid[qword[m + NTY]] == 0] {
                return 0;
            };
            op set[m] = qword[m + NNEXT];
        };
        return 1;
    };
    if[k == TY_UNION] {
        // T | null is zero-valid (zero is null); otherwise the first variant
        mut expr[v] = qword[t + TA];
        limit[][v != 0][] {
            if[qword[v + VPAY] != 0 && qword[qword[v + VPAY]] == TY_NULL] {
                return 1;
            };
            op set[v] = qword[v + VNEXT];
        };
        expr[v0] = qword[t + TA];
        if[v0 == 0 || qword[v0 + VPAY] == 0] {
            return 1;
        };
        return sf_zero_valid[qword[v0 + VPAY]];
    };
    return 1;
}

// ── uses ────────────────────────────────────────────────────────────────

declare func[sf_report(s[ptr], n[ptr], code[ptr], a[ptr], b[ptr])] return[void] {
    if[(sf_flags[s] & SF_REPORTED) != 0] {
        return;
    };
    eval sf_set_flag[s, SF_REPORTED];
    eval sem_err[code, n, msg_name[a, qword[s + SNAME], qword[s + SLEN], b]];
}

// a read of binding n: moved (S017), invalidated (S018), uninitialized
// (S023)
declare func[sf_use(n[ptr])] return[void] {
    expr[s] = qword[n + NE];
    if[sf_is_frame_sym[s] == 0] {
        return;
    };
    expr[f] = sf_flags[s];
    if[(f & SF_MOVED) != 0] {
        eval sf_report[s, n, "S017", "Use of '", "' after its owned value was moved"];
    } elif[(f & SF_DEAD) != 0] {
        eval sf_report[s, n, "S018", "Use of '", "' after its root was invalidated (moved, freed, or lent inout)"];
    } elif[(f & SF_UNINIT) != 0 && (f & SF_ASSIGNED) == 0] {
        eval sf_report[s, n, "S023", "Read of '", "' before it is initialized on every path (its type has no zero value)"];
    };
}

// ── flow: the flags at branches ─────────────────────────────────────────
//
// Every flag change is logged in G_sf_trail. A mark is the log position and
// entry count before a branch; a capture lists the entries a branch touched
// (plus those it created) with their flags; a rewind undoes the log back to
// the mark. Entries created since the mark are left as they are. Untouched
// entries keep the flags they had at the mark, and every combination below
// leaves those alone, so a branch costs what it touches, not the whole
// table.

// set entry en's flags, logging the old ones
declare func[sf_wflags(en[ptr], v[int])] return[void] {
    if[qword[en + 16] == v] {
        return;
    };
    if[G_sf_ntrail >= G_sf_trailcap] {
        op set[G_sf_trail] = fe_grow[G_sf_trail, G_sf_trailcap * 16];
        op set[G_sf_trailcap] = G_sf_trailcap * 2;
    };
    expr[t] = G_sf_trail + G_sf_ntrail * 16;
    op set[qword[t]] = (en - G_sf_tab) / 32;
    op set[qword[t + 8]] = qword[en + 16];
    op set[G_sf_ntrail] += 1;
    op set[qword[en + 16]] = v;
}

// [log position, entry count]
declare func[sf_mark()] return[ptr] {
    expr[m] = fe_alloc[16];
    op set[qword[m]] = G_sf_ntrail;
    op set[qword[m + 8]] = G_sf_n;
    return m;
}

// a fresh stamp for marking entries in their scratch word: the stamp in
// the high half, a position in the low half
declare func[sf_new_stamp()] return[int] {
    op set[G_sf_stamp] += 1;
    return G_sf_stamp << 32;
}

declare func[sf_stamped(en[ptr], st[int])] return[int] {
    if[(qword[en + 24] & (0 - 4294967296)) == st] {
        return 1;
    };
    return 0;
}

// the flags since mark m as [entry count, items, (index, flags) ...]
declare func[sf_capture(m[ptr])] return[ptr] {
    expr[n0] = qword[m + 8];
    expr[room] = G_sf_ntrail - qword[m] + G_sf_n - n0;
    expr[c] = fe_alloc[16 + room * 16];
    op set[qword[c]] = G_sf_n;
    mut expr[k] = 0;
    expr[st] = sf_new_stamp[];
    mut expr[t] = qword[m];
    limit[][t < G_sf_ntrail][t += 1] {
        expr[i] = qword[G_sf_trail + t * 16];
        expr[en] = G_sf_tab + i * 32;
        if[i < n0 && sf_stamped[en, st] == 0] {
            op set[qword[en + 24]] = st;
            op set[qword[c + 16 + k * 16]] = i;
            op set[qword[c + 24 + k * 16]] = qword[en + 16];
            op set[k] += 1;
        };
    };
    mut expr[i2] = n0;
    limit[][i2 < G_sf_n][i2 += 1] {
        op set[qword[c + 16 + k * 16]] = i2;
        op set[qword[c + 24 + k * 16]] = qword[G_sf_tab + i2 * 32 + 16];
        op set[k] += 1;
    };
    op set[qword[c + 8]] = k;
    return c;
}

// undo every flag change since mark m on the entries that existed then
declare func[sf_rewind(m[ptr])] return[void] {
    expr[n0] = qword[m + 8];
    mut expr[t] = G_sf_ntrail - 1;
    limit[][t >= qword[m]][t -= 1] {
        expr[i] = qword[G_sf_trail + t * 16];
        if[i < n0] {
            op set[qword[G_sf_tab + i * 32 + 16]] = qword[G_sf_trail + t * 16 + 8];
        };
    };
    op set[G_sf_ntrail] = qword[m];
}

// put a capture's flags back (after a rewind)
declare func[sf_apply(c[ptr])] return[void] {
    mut expr[k] = 0;
    limit[][k < qword[c + 8]][k += 1] {
        eval sf_wflags[G_sf_tab + qword[c + 16 + k * 16] * 32, qword[c + 24 + k * 16]];
    };
}

// two paths meet: assigned on both, moved / dead / reported on either
declare func[sf_mflags(fx[int], fy[int])] return[int] {
    expr[both] = fx & fy & SF_ASSIGNED;
    expr[either] = (fx | fy) & (SF_MOVED | SF_DEAD | SF_REPORTED);
    return (fx & (SF_OWN | SF_UNINIT)) | both | either;
}

// captures x and y (taken from one mark, after a rewind) merged over x's
// entries; y's entries past x's count are not part of the result
declare func[sf_merge(x[ptr], y[ptr])] return[ptr] {
    expr[c] = fe_alloc[16 + (qword[x + 8] + qword[y + 8]) * 16];
    op set[qword[c]] = qword[x];
    mut expr[k] = 0;
    // x's flags by entry, through the scratch word
    expr[sx] = sf_new_stamp[];
    mut expr[a] = 0;
    limit[][a < qword[x + 8]][a += 1] {
        op set[qword[G_sf_tab + qword[x + 16 + a * 16] * 32 + 24]] = sx | a;
    };
    expr[sy] = sf_new_stamp[];
    mut expr[b] = 0;
    limit[][b < qword[y + 8]][b += 1] {
        expr[i] = qword[y + 16 + b * 16];
        expr[en] = G_sf_tab + i * 32;
        if[i < qword[x]] {
            mut expr[fx] = qword[en + 16];
            if[sf_stamped[en, sx] == 1] {
                op set[fx] = qword[x + 24 + (qword[en + 24] & 4294967295) * 16];
            };
            op set[qword[c + 16 + k * 16]] = i;
            op set[qword[c + 24 + k * 16]] = sf_mflags[fx, qword[y + 24 + b * 16]];
            op set[k] += 1;
        };
        op set[qword[en + 24]] = sy;
    };
    op set[a] = 0;
    limit[][a < qword[x + 8]][a += 1] {
        expr[i] = qword[x + 16 + a * 16];
        expr[en] = G_sf_tab + i * 32;
        if[sf_stamped[en, sy] == 0] {
            // not on y's list: y left it as it was at the mark
            expr[fx] = qword[x + 24 + a * 16];
            mut expr[fy] = fx;
            if[i < qword[y]] {
                op set[fy] = qword[en + 16];
            };
            op set[qword[c + 16 + k * 16]] = i;
            op set[qword[c + 24 + k * 16]] = sf_mflags[fx, fy];
            op set[k] += 1;
        };
    };
    op set[qword[c + 8]] = k;
    return c;
}

// a loop body may run zero times: assignments do not count after it,
// moves and invalidations do (m is the mark before the body)
declare func[sf_after_loop(m[ptr])] return[void] {
    expr[body] = sf_capture[m];
    eval sf_rewind[m];
    mut expr[k] = 0;
    limit[][k < qword[body + 8]][k += 1] {
        expr[i] = qword[body + 16 + k * 16];
        if[i < qword[m + 8]] {
            expr[en] = G_sf_tab + i * 32;
            eval sf_wflags[en, qword[en + 16] | (qword[body + 24 + k * 16] & (SF_MOVED | SF_DEAD | SF_REPORTED))];
        };
    };
}

// does control leave the enclosing flow at the end of n?
declare func[sf_exits(n[ptr])] return[int] {
    if[n == 0] {
        return 0;
    };
    expr[k] = qword[n];
    if[k == N_RETURN || k == N_HALT || k == N_BREAK || k == N_CONTINUE] {
        return 1;
    };
    if[k == N_BLOCK] {
        mut expr[x] = qword[n + NA];
        limit[][x != 0][] {
            if[sf_exits[x] == 1] {
                return 1;
            };
            op set[x] = qword[x + NNEXT];
        };
        return 0;
    };
    if[k == N_IF && qword[n + NC] != 0] {
        if[sf_exits[qword[n + NB]] == 1 && sf_exits[qword[n + NC]] == 1] {
            return 1;
        };
        return 0;
    };
    if[k == N_APPLY && qword[n + NF] == AK_PANIC] {
        return 1;
    };
    if[k == N_EVAL || k == N_EXPRSTMT || k == N_OPSTMT] {
        return sf_exits[qword[n + NA]];
    };
    return 0;
}

// ── the walk ────────────────────────────────────────────────────────────

declare func[sf_list(first[ptr])] return[void] {
    mut expr[x] = first;
    limit[][x != 0][] {
        eval sf_node[x];
        op set[x] = qword[x + NNEXT];
    };
}

// if / elif / else: each branch from the same state, merged after
declare func[sf_if(n[ptr])] return[void] {
    eval sf_node[qword[n + NA]];
    expr[pre] = sf_mark[];
    eval sf_node[qword[n + NB]];
    expr[t_exit] = sf_exits[qword[n + NB]];
    expr[after_then] = sf_capture[pre];
    eval sf_rewind[pre];
    mut expr[e_exit] = 0;
    if[qword[n + NC] != 0] {
        eval sf_node[qword[n + NC]];
        op set[e_exit] = sf_exits[qword[n + NC]];
    };
    expr[after_else] = sf_capture[pre];
    eval sf_rewind[pre];
    if[e_exit == 1 && t_exit == 0] {
        eval sf_apply[after_then];
    } elif[t_exit == 0 && e_exit == 0] {
        eval sf_apply[sf_merge[after_then, after_else]];
    } else {
        // the else path's state carries on (both exiting: as it was)
        eval sf_apply[after_else];
    };
}

// Ok[p] => on a call that returns `own T!E`: p owns the block (book 5.10)
declare func[sf_own_payload(pat[ptr], scrut[ptr])] return[void] {
    if[pat == 0 || qword[pat] != N_APPLY || qword[pat + NA] == 0 || qword[qword[pat + NA]] != N_IDENT] {
        return;
    };
    expr[head] = qword[pat + NA];
    if[range_is[qword[head + NA], qword[head + NB], "Ok"] != 1] {
        return;
    };
    expr[a] = qword[pat + NB];
    if[a == 0 || qword[a] != N_IDENT || qword[a + NNEXT] != 0] {
        return;
    };
    expr[s] = qword[a + NE];
    if[s == 0] {
        return;
    };
    eval sf_entry[s];
    eval sf_put[s, sf_prov_as[scrut, qword[s + STYPE]]];
    eval sf_set_flag[s, SF_OWN];
}

declare func[sf_match(n[ptr])] return[void] {
    eval sf_node[qword[n + NA]];
    expr[pre] = sf_mark[];
    mut expr[acc] = 0;
    mut expr[arm] = qword[n + NB];
    expr[scrut_own] = sf_expr_own[qword[n + NA]];
    limit[][arm != 0][] {
        eval sf_node[qword[arm + NB]];
        if[scrut_own == 1] {
            eval sf_own_payload[qword[arm + NA], qword[n + NA]];
        };
        eval sf_node[qword[arm + NC]];
        if[sf_exits[qword[arm + NC]] == 0] {
            expr[cur] = sf_capture[pre];
            eval sf_rewind[pre];
            if[acc == 0] {
                op set[acc] = cur;
            } else {
                op set[acc] = sf_merge[acc, cur];
            };
        } else {
            eval sf_rewind[pre];
        };
        op set[arm] = qword[arm + NNEXT];
    };
    if[acc != 0] {
        eval sf_apply[acc];
    };
}

declare func[sf_loop_body(b[ptr])] return[void] {
    expr[pre] = sf_mark[];
    eval sf_node[b];
    eval sf_after_loop[pre];
}

// set place = value
declare func[sf_set(n[ptr])] return[void] {
    expr[place] = qword[n + NA];
    expr[value] = qword[n + NB];
    eval sf_effect_write[n, place];
    mut expr[plain] = 0;
    if[qword[n + NC] == T_EQ || qword[n + NC] == 0] {
        op set[plain] = 1;
    };
    if[qword[place] != N_IDENT || plain == 0] {
        eval sf_node[place];
    };
    eval sf_node[value];
    if[plain == 0] {
        return;
    };
    eval sf_store[place, value];
    eval sf_consume[value];
    if[qword[place] == N_IDENT] {
        expr[ps] = qword[place + NE];
        expr[pf] = sf_flags[ps];
        if[sf_is_frame_sym[ps] == 1 && (pf & SF_OWN) != 0 && (pf & SF_MOVED) == 0 && ((pf & SF_UNINIT) == 0 || (pf & SF_ASSIGNED) != 0)] {
            // the old block is not freed by overwriting it (book 5.10)
            eval diag_report[PH_WARNING, "W038", msg_name["Overwriting '", qword[ps + SNAME], qword[ps + SLEN], "' while it may still own a block leaks that block (free or move it first)"], qword[n + NSRC], qword[n + NPOS]];
        };
        if[sf_is_frame_sym[ps] == 1] {
            // rebinding a pointer-bearing root ends what was borrowed from
            // it; the binding itself is available again
            if[sf_bearing[qword[ps + STYPE]] == 1] {
                eval sf_invalidate[ps];
            };
            eval sf_clear_flag[ps, SF_MOVED | SF_DEAD];
            eval sf_set_flag[ps, SF_ASSIGNED];
            if[sf_expr_own[value] == 1] {
                eval sf_set_flag[ps, SF_OWN];
            };
        };
    };
}

declare func[sf_bind(n[ptr])] return[void] {
    expr[init] = qword[n + ND];
    eval sf_node[init];
    expr[s] = qword[n + NE];
    if[s == 0] {
        return;
    };
    eval sf_entry[s];
    if[init != 0] {
        eval sf_put[s, sf_prov_as[init, qword[s + STYPE]]];
        if[sf_type_own[qword[n + NC]] == 1 || sf_expr_own[init] == 1] {
            eval sf_set_flag[s, SF_OWN];
        };
        eval sf_consume[init];
    } else {
        if[sf_type_own[qword[n + NC]] == 1] {
            eval sf_set_flag[s, SF_OWN];
        };
        if[sf_zero_valid[qword[s + STYPE]] == 0 || sf_type_own[qword[n + NC]] == 1] {
            eval sf_set_flag[s, SF_UNINIT];
        };
    };
}

// closure captures (13.16.2): move[x] moves, value[x] of an owned value
// copies it (S020), borrow[x] reads it
declare func[sf_closure(n[ptr])] return[void] {
    mut expr[c] = qword[n + NA];
    limit[][c != 0][] {
        mut expr[src] = c;
        if[qword[c] == N_APPLY] {
            op set[src] = qword[c + NB];
        };
        if[src != 0 && qword[src] == N_IDENT] {
            eval sf_use[src];
            expr[os] = sf_own_ident[src];
            if[os != 0] {
                if[qword[c + ND] == 2] {
                    eval sf_move[os];
                } elif[qword[c + ND] == 0] {
                    eval sem_err["S020", c, msg_name["value[", qword[os + SNAME], qword[os + SLEN], "] would copy an owned value; capture it with move[...]"]];
                };
            };
        };
        op set[c] = qword[c + NNEXT];
    };
}

declare func[sf_node(n[ptr])] return[void] {
    if[n == 0] {
        return;
    };
    expr[k] = qword[n];
    if[k == N_IDENT] {
        eval sf_use[n];
        eval sf_effect_read[n];
        return;
    };
    if[k == N_BLOCK] {
        eval sf_list[qword[n + NA]];
        return;
    };
    if[k == N_BIND] {
        eval sf_bind[n];
        return;
    };
    if[k == N_SET || k == N_ASSIGN] {
        eval sf_set[n];
        return;
    };
    if[k == N_RETURN] {
        eval sf_node[qword[n + NA]];
        eval sf_return[qword[n + NA]];
        eval sf_consume[qword[n + NA]];
        return;
    };
    if[k == N_IF] {
        eval sf_if[n];
        return;
    };
    if[k == N_GUARD] {
        eval sf_node[qword[n + NA]];
        expr[pre] = sf_mark[];
        eval sf_node[qword[n + NB]];
        eval sf_rewind[pre];
        return;
    };
    if[k == N_LIMIT] {
        eval sf_node[qword[n + NA]];
        eval sf_node[qword[n + NB]];
        expr[pre] = sf_mark[];
        eval sf_node[qword[n + ND]];
        eval sf_node[qword[n + NC]];
        eval sf_after_loop[pre];
        return;
    };
    if[k == N_OVER] {
        eval sf_node[qword[n + NC]];
        eval sf_node[qword[n + ND]];
        eval sf_node[qword[n + NE]];
        eval sf_loop_body[qword[n + NF]];
        return;
    };
    if[k == N_MATCH] {
        eval sf_match[n];
        return;
    };
    if[k == N_CLOSURE] {
        eval sf_closure[n];
        return;
    };
    if[k == N_EVAL || k == N_OPSTMT || k == N_EXPRSTMT || k == N_DEFER || k == N_EVALEXPR || k == N_ADDR || k == N_DEREF || k == N_AS || k == N_TRY || k == N_BLOCKEXPR] {
        eval sf_node[qword[n + NA]];
        return;
    };
    if[k == N_MEMBER] {
        if[qword[n + NF] == AK_FIELD || qword[n + NF] == AK_LEN || qword[n + NF] == AK_TAG || qword[n + NF] == AK_OPCALL] {
            eval sf_node[qword[n + NA]];
        };
        return;
    };
    if[k == N_UNARY] {
        eval sf_node[qword[n + NB]];
        return;
    };
    if[k == N_BINARY] {
        eval sf_node[qword[n + NB]];
        eval sf_node[qword[n + NC]];
        return;
    };
    if[k == N_CATCH] {
        eval sf_node[qword[n + NA]];
        return;
    };
    if[k == N_TUPLE || k == N_ARRAYLIT] {
        eval sf_list[qword[n + NA]];
        mut expr[te] = qword[n + NA];
        limit[][te != 0][] {
            eval sf_consume[te];
            op set[te] = qword[te + NNEXT];
        };
        return;
    };
    if[k == N_NAMEDARG] {
        eval sf_node[qword[n + NC]];
        return;
    };
    if[k == N_APPLY] {
        expr[ak] = qword[n + NF];
        expr[callee] = qword[n + NA];
        if[ak == AK_INDEX || ak == AK_SLICE || ak == AK_LEN] {
            eval sf_node[callee];
        } elif[ak == AK_CALL && callee != 0 && qword[callee] != N_IDENT] {
            eval sf_node[callee];
        };
        eval sf_list[qword[n + NB]];
        if[ak == AK_CALL] {
            eval sf_check_call[n];
            eval sf_effect_call[n];
        } elif[ak == AK_OUT || ak == AK_PRINT || ak == AK_IN || ak == AK_SCAN] {
            if[G_sf_level == 1 || G_sf_level == 2] {
                eval sf_effect_err[n, "performs I/O"];
            };
        } elif[ak == AK_TAKE || ak == AK_SWAP] {
            expr[tr] = sf_root[qword[n + NB]];
            if[tr != 0 && sf_is_noescape_param[tr] == 1] {
                eval sem_err["S019", n, msg_name["Exclusivity violation: take / swap through '", qword[tr + SNAME], qword[tr + SLEN], "', a noescape parameter (it needs inout or own)"]];
            };
            if[ak == AK_SWAP] {
                eval sf_consume[qword[qword[n + NB] + NNEXT]];
            };
            if[tr != 0] {
                eval sf_invalidate[tr];
            };
        } elif[ak == AK_VARIANT || ak == AK_INSTANCE] {
            mut expr[va] = qword[n + NB];
            limit[][va != 0][] {
                mut expr[vv] = va;
                if[qword[va] == N_NAMEDARG] {
                    op set[vv] = qword[va + NC];
                };
                eval sf_consume[vv];
                op set[va] = qword[va + NNEXT];
            };
        };
        return;
    };
}

// check one function (N_FUNC / N_OPDECL) after its body was type-checked
declare func[safety_check_fn(fn[ptr])] return[void] {
    if[G_sf_tab == 0] {
        op set[G_sf_tab] = fe_alloc[4096 * 32];
        op set[G_sf_cap] = 4096;
    };
    op set[G_sf_n] = 0;
    op set[G_sf_gen] += 1;
    if[G_sf_trail == 0] {
        op set[G_sf_trail] = fe_alloc[4096 * 16];
        op set[G_sf_trailcap] = 4096;
    };
    op set[G_sf_ntrail] = 0;
    op set[G_sf_fn] = fn;
    op set[G_sf_ret] = qword[fn + NTY];
    op set[G_sf_single] = 0;
    op set[G_sf_level] = sf_level_of[fn];
    // parameters: a noescape pointer parameter is a root of its own
    mut expr[count] = 0;
    mut expr[p] = qword[fn + NC];
    limit[][p != 0][] {
        expr[ps] = qword[p + NE];
        if[ps != 0] {
            eval sf_entry[ps];
            if[sf_param_counts[p] == 1] {
                eval sf_put[ps, ps];
                op set[count] += 1;
                op set[G_sf_single] = ps;
            };
            if[sf_type_own[qword[p + NC]] == 1] {
                eval sf_set_flag[ps, SF_OWN];
            };
        };
        op set[p] = qword[p + NNEXT];
    };
    if[count != 1] {
        op set[G_sf_single] = 0;
    };
    expr[body] = qword[fn + NE];
    if[body != 0 && qword[body] == N_BLOCK] {
        eval sf_list[qword[body + NA]];
    };
}

// ── effect levels (book 17.9.1) ─────────────────────────────────────────

declare func[sf_level_of(fn[ptr])] return[int] {
    if[fn == 0] {
        return 0;
    };
    expr[f] = qword[fn + NFLAGS];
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

declare func[sf_level_name(l[int])] return[ptr] {
    if[l == 1] {
        return "pure";
    };
    if[l == 2] {
        return "readonly";
    };
    return "isolated";
}

declare func[sf_effect_err(n[ptr], what[ptr])] return[void] {
    expr[b] = buf_new[96];
    eval buf_cstr[b, "A "];
    eval buf_cstr[b, sf_level_name[G_sf_level]];
    eval buf_cstr[b, " function cannot do this: it "];
    eval buf_cstr[b, what];
    eval buf_cstr[b, " (book 17.9.1)"];
    eval sem_err["S054", n, buf_cstr_copy[b]];
}

// writes: pure and readonly change only their own locals; isolated
// leaves mutable globals alone
declare func[sf_effect_write(n[ptr], place[ptr])] return[void] {
    if[G_sf_level == 0 || G_sf_level == 4] {
        return;
    };
    expr[pk] = sf_place_kind[place];
    if[G_sf_level == 3] {
        if[pk == 1] {
            eval sf_effect_err[n, "writes a mutable global"];
        };
        return;
    };
    expr[ps] = sf_place_sym[place];
    if[pk != 0 || ps == 0 || qword[ps] != SK_LOCAL] {
        eval sf_effect_err[n, "writes memory other than its own locals"];
    };
}

// a global whose type is a store[sync]: atomic cells whose only access is
// through their own (atomic) operations, so isolated code may use it
declare func[sf_sync_global(s[ptr])] return[int] {
    expr[t] = qword[s + STYPE];
    if[t == 0 || qword[t] != TY_STORE] {
        return 0;
    };
    expr[st] = qword[t + TC];
    if[st == 0 || qword[st] != N_STORE || qword[st + ND] == 0 || qword[qword[st + ND]] != N_IDENT] {
        return 0;
    };
    return range_is[qword[qword[st + ND] + NA], qword[qword[st + ND] + NB], "sync"];
}

// reads: pure and isolated code does not read mutable globals (a sync global is exempt)
declare func[sf_effect_read(n[ptr])] return[void] {
    if[G_sf_level != 1 && G_sf_level != 3] {
        return;
    };
    expr[s] = qword[n + NE];
    if[s != 0 && qword[s] == SK_GLOBAL && (qword[s + SFLAGS] & SF_MUT) != 0 && sf_sync_global[s] == 0] {
        eval sf_effect_err[n, "reads a mutable global"];
    };
}

// calls: only functions of a compatible level
declare func[sf_effect_call(n[ptr])] return[void] {
    if[G_sf_level == 0 || G_sf_level == 4] {
        return;
    };
    expr[d] = sf_callee_decl[n];
    if[d == 0] {
        // a call through a function pointer: its type carries the level
        expr[pc] = qword[n + NA];
        mut expr[pt] = 0;
        if[pc != 0] {
            op set[pt] = qword[pc + NTY];
        };
        if[pt != 0 && qword[pt] == TY_FUNC] {
            expr[pe] = qword[pt + TTAG];
            if[pe == 1 || (pe == 3 && G_sf_level == 3)] {
                return;
            };
        };
        eval sf_effect_err[n, "calls a function whose effects are unknown"];
        return;
    };
    expr[f] = qword[d + NFLAGS];
    mut expr[ok] = 0;
    if[(f & F_PURE) != 0 && (f & F_FOREIGN) == 0] {
        op set[ok] = 1;
    } elif[G_sf_level == 2 && (f & F_READONLY) != 0] {
        op set[ok] = 1;
    } elif[G_sf_level == 3 && (f & F_ISOLATED) != 0] {
        op set[ok] = 1;
    };
    if[ok == 0] {
        eval sf_effect_err[n, msg_name["calls '", qword[d + NA], qword[d + NB], "', which is not of a compatible level"]];
    };
}

// the root of the pointer a store goes through: deref[p].f, p[i], p.f
declare func[sf_store_root(n[ptr])] return[ptr] {
    if[n == 0] {
        return 0;
    };
    expr[k] = qword[n];
    if[k == N_DEREF] {
        return sf_prov[qword[n + NA]];
    };
    if[k == N_MEMBER] {
        expr[ot] = sf_ty[qword[n + NA]];
        if[ot != 0 && qword[ot] == TY_PTR] {
            return sf_prov[qword[n + NA]];
        };
        return sf_store_root[qword[n + NA]];
    };
    if[k == N_APPLY && qword[n + NF] == AK_INDEX] {
        expr[bt] = sf_ty[qword[n + NA]];
        if[bt != 0 && qword[bt] == TY_ARRAY] {
            return sf_store_root[qword[n + NA]];
        };
        return sf_prov[qword[n + NA]];
    };
    return 0;
}
