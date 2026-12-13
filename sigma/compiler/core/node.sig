/*
 * core/node — the generic AST node record.
 *
 * Every node, whatever its kind, is a record of NODE_SIZE bytes: a kind, a position, a
 * source, the fields a-f, the next sibling, a type, flags, a symbol and the token span
 * (offsets in core/defs.sig). Code that holds a node of one known kind reads it through
 * that feature's ast.sig; code that walks nodes of any kind reads the shared record here.
 */
// Written once by nodeacc.py (now in git history); maintained by hand since.

use[NA, NB, NC, ND, NE, NF, NFLAGS, NNEXT, NODE_SIZE, NPOS, NSRC, NSYM, NTY, NX from defs];
use[cstr_addr, fe_alloc, fe_copy from rt];
use[as_sym, sym_h, symbol from records];

// the kind of a node (N_* in core/syntax.sig)
export func node_kind[n: i64] return[i64] {
    @unsafe {
        return deref[bitcast[n, rawptr], i64];
    };
}

export func node_a[n: i64] return[i64] {
    @unsafe {
        return deref[bitcast[n +% NA, rawptr], i64];
    };
}

export func node_set_a[n: i64, v_text: cstr] {
    expr v = cstr_addr[v_text];
    @unsafe {
        set deref[bitcast[n +% NA, rawptr], i64] = v;
    };
}

export func node_b[n: i64] return[i64] {
    @unsafe {
        return deref[bitcast[n +% NB, rawptr], i64];
    };
}

export func node_set_b[n: i64, v_text: cstr] {
    expr v = cstr_addr[v_text];
    @unsafe {
        set deref[bitcast[n +% NB, rawptr], i64] = v;
    };
}

export func node_c[n: i64] return[i64] {
    @unsafe {
        return deref[bitcast[n +% NC, rawptr], i64];
    };
}

export func node_set_c[n: i64, v: i64] {
    @unsafe {
        set deref[bitcast[n +% NC, rawptr], i64] = v;
    };
}

export func node_d[n: i64] return[i64] {
    @unsafe {
        return deref[bitcast[n +% ND, rawptr], i64];
    };
}

export func node_set_d[n: i64, v: i64] {
    @unsafe {
        set deref[bitcast[n +% ND, rawptr], i64] = v;
    };
}

export func node_e[n: i64] return[i64] {
    @unsafe {
        return deref[bitcast[n +% NE, rawptr], i64];
    };
}

export func node_set_e[n: i64, v: i64] {
    @unsafe {
        set deref[bitcast[n +% NE, rawptr], i64] = v;
    };
}

// the E slot as the symbol a resolved identifier, member, binding, parameter or
// pattern binds (set by sema); other node kinds keep other things there
export func node_binding[n: i64] return[ptr[symbol]] {
    @unsafe {
        return as_sym[deref[bitcast[n +% NE, rawptr], i64]];
    };
}

export func node_set_binding[n: i64, s: ptr[symbol]] {
    @unsafe {
        set deref[bitcast[n +% NE, rawptr], i64] = sym_h[s];
    };
}

export func node_f[n: i64] return[i64] {
    @unsafe {
        return deref[bitcast[n +% NF, rawptr], i64];
    };
}

export func node_set_f[n: i64, v: i64] {
    @unsafe {
        set deref[bitcast[n +% NF, rawptr], i64] = v;
    };
}

export func node_pos[n: i64] return[i64] {
    @unsafe {
        return deref[bitcast[n +% NPOS, rawptr], i64];
    };
}

export func node_set_pos[n: i64, v: i64] {
    @unsafe {
        set deref[bitcast[n +% NPOS, rawptr], i64] = v;
    };
}

export func node_src[n: i64] return[i64] {
    @unsafe {
        return deref[bitcast[n +% NSRC, rawptr], i64];
    };
}

export func node_set_src[n: i64, v: i64] {
    @unsafe {
        set deref[bitcast[n +% NSRC, rawptr], i64] = v;
    };
}

export func node_next[n: i64] return[i64] {
    @unsafe {
        return deref[bitcast[n +% NNEXT, rawptr], i64];
    };
}

export func node_set_next[n: i64, v: i64] {
    @unsafe {
        set deref[bitcast[n +% NNEXT, rawptr], i64] = v;
    };
}

export func node_ty[n: i64] return[i64] {
    @unsafe {
        return deref[bitcast[n +% NTY, rawptr], i64];
    };
}

export func node_set_ty[n: i64, v: i64] {
    @unsafe {
        set deref[bitcast[n +% NTY, rawptr], i64] = v;
    };
}

export func node_flags[n: i64] return[i64] {
    @unsafe {
        return deref[bitcast[n +% NFLAGS, rawptr], i64];
    };
}

export func node_set_flags[n: i64, v: i64] {
    @unsafe {
        set deref[bitcast[n +% NFLAGS, rawptr], i64] = v;
    };
}

/*
 * The NSYM slot holds one of three things, by node kind; each has its own
 * accessor so a call site says which it means:
 *   - the symbol a declaration, identifier or member names (node_symbol)
 *   - the enum or error variant a pattern, enum member or `as` cast picks
 *     (node_variant)
 *   - a closure's number, which names its function clo.N (node_closure_id)
 */
export func node_symbol[n: i64] return[ptr[symbol]] {
    @unsafe {
        return as_sym[deref[bitcast[n +% NSYM, rawptr], i64]];
    };
}

export func node_set_symbol[n: i64, s: ptr[symbol]] {
    @unsafe {
        set deref[bitcast[n +% NSYM, rawptr], i64] = sym_h[s];
    };
}

export func node_variant[n: i64] return[i64] {
    @unsafe {
        return deref[bitcast[n +% NSYM, rawptr], i64];
    };
}

export func node_set_variant[n: i64, v: i64] {
    @unsafe {
        set deref[bitcast[n +% NSYM, rawptr], i64] = v;
    };
}

export func node_closure_id[n: i64] return[i64] {
    @unsafe {
        return deref[bitcast[n +% NSYM, rawptr], i64];
    };
}

export func node_set_closure_id[n: i64, id: i64] {
    @unsafe {
        set deref[bitcast[n +% NSYM, rawptr], i64] = id;
    };
}

/*
 * ── the extension record ─────────────────────────────────────────────────
 * The fields only declarations and injected nodes use (core/defs.sig, +104),
 * allocated the first time one is set: reading one of a node without the
 * record gives 0, as reading the field of a fresh node did.
 */
store node_ext {
    mut toks:  i64;
    mut toki:  i64;
    mut tokn:  i64;
    mut con:   i64;
    mut spant: i64;
    mut span0: i64;
    mut span1: i64;
    mut prov:  i64;
}

// n's extension record, or 0
func ext_of[n: i64] return[i64] {
    @unsafe {
        return deref[bitcast[n +% NX, rawptr], i64];
    };
}

// n's extension record, made when it has none
func ext_make[n: i64] return[ptr[node_ext]] {
    @unsafe {
        mut x: i64 = deref[bitcast[n +% NX, rawptr], i64];
        if[x == 0] {
            set x                                    = fe_alloc[sizeof[node_ext] as i64];
            set deref[bitcast[n +% NX, rawptr], i64] = x;
        };
        return bitcast[x, ptr[node_ext]];
    };
}

func ext_p[x: i64] return[ptr[node_ext]] {
    @unsafe {
        return bitcast[x, ptr[node_ext]];
    };
}

export func node_toks[n: i64] return[i64] {
    expr x = ext_of[n];
    if[x == 0] {
        return 0;
    };
    return ext_p[x].toks;
}

export func node_set_toks[n: i64, v: i64] {
    if[v == 0 && ext_of[n] == 0] {
        return;
    };
    set ext_make[n].toks = v;
}

export func node_toki[n: i64] return[i64] {
    expr x = ext_of[n];
    if[x == 0] {
        return 0;
    };
    return ext_p[x].toki;
}

export func node_set_toki[n: i64, v: i64] {
    if[v == 0 && ext_of[n] == 0] {
        return;
    };
    set ext_make[n].toki = v;
}

export func node_tokn[n: i64] return[i64] {
    expr x = ext_of[n];
    if[x == 0] {
        return 0;
    };
    return ext_p[x].tokn;
}

export func node_set_tokn[n: i64, v: i64] {
    if[v == 0 && ext_of[n] == 0] {
        return;
    };
    set ext_make[n].tokn = v;
}

export func node_con[n: i64] return[i64] {
    expr x = ext_of[n];
    if[x == 0] {
        return 0;
    };
    return ext_p[x].con;
}

export func node_set_con[n: i64, v: i64] {
    if[v == 0 && ext_of[n] == 0] {
        return;
    };
    set ext_make[n].con = v;
}

export func node_spant[n: i64] return[i64] {
    expr x = ext_of[n];
    if[x == 0] {
        return 0;
    };
    return ext_p[x].spant;
}

export func node_set_spant[n: i64, v: i64] {
    if[v == 0 && ext_of[n] == 0] {
        return;
    };
    set ext_make[n].spant = v;
}

export func node_span0[n: i64] return[i64] {
    expr x = ext_of[n];
    if[x == 0] {
        return 0;
    };
    return ext_p[x].span0;
}

export func node_set_span0[n: i64, v: i64] {
    if[v == 0 && ext_of[n] == 0] {
        return;
    };
    set ext_make[n].span0 = v;
}

export func node_span1[n: i64] return[i64] {
    expr x = ext_of[n];
    if[x == 0] {
        return 0;
    };
    return ext_p[x].span1;
}

export func node_set_span1[n: i64, v: i64] {
    if[v == 0 && ext_of[n] == 0] {
        return;
    };
    set ext_make[n].span1 = v;
}

// the provenance record of an injected node (0: parsed from source)
export func node_prov[n: i64] return[i64] {
    expr x = ext_of[n];
    if[x == 0] {
        return 0;
    };
    return ext_p[x].prov;
}

export func node_set_prov[n: i64, v: i64] {
    if[v == 0 && ext_of[n] == 0] {
        return;
    };
    set ext_make[n].prov = v;
}

// the address of n's contract list head (list_append's head pointer)
export func node_con_at[n: i64] return[i64] {
    @unsafe {
        return bitcast[ext_make[n], i64] +% 24; // node_ext.con
    };
}

// dst becomes a copy of src, with its own extension record
export func node_copy[dst: i64, src: i64] {
    fe_copy[dst, src, NODE_SIZE];
    expr x = ext_of[src];
    if[x != 0] {
        expr y = fe_alloc[sizeof[node_ext] as i64];
        fe_copy[y, x, sizeof[node_ext] as i64];
        @unsafe {
            set deref[bitcast[dst +% NX, rawptr], i64] = y;
        };
    };
}

// a new copy of src
export func node_clone[src: i64] return[i64] {
    expr n = fe_alloc[NODE_SIZE];
    node_copy[n, src];
    return n;
}
