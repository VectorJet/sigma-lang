/*
 * features/profiles/secret — the secrets of a constant_time function (book
 * 17.9.3), split from features/profiles/check: which symbols hold a secret
 * value or reach secret memory, and how secrecy flows through bindings,
 * stores, loads and call results. check.sig walks the body and reports;
 * this module only answers what is secret.
 */

use[
    AK_CALL,
    AK_FIELD,
    AK_INDEX,
    AK_LEN,
    AK_OPCALL,
    AK_SIZEOF,
    AK_SLICE,
    SK_LOCAL,
    SK_PARAM,
    TY_BOOL,
    TY_CHAR,
    TY_F32,
    TY_F64,
    TY_INT,
    T_EQ,
    from defs
];
use[
    N_ADDR,
    N_APPLY,
    N_ARRAYLIT,
    N_AS,
    N_BINARY,
    N_CATCH,
    N_DEREF,
    N_EXPRSTMT,
    N_IDENT,
    N_MEMBER,
    N_NAMEDARG,
    N_TRY,
    N_TUPLE,
    N_UNARY,
    from syntax
];
use[fe_alloc from rt];
use[
    node_a,
    node_e,
    node_f,
    node_kind,
    node_next,
    from node
];
use[as_sym, as_ty, symbol from records];
use[catch_operand from sigma::compiler::features::errors::ast];
use[
    apply_args,
    apply_callee,
    arraylit_elements,
    binary_lhs,
    binary_rhs,
    member_object,
    namedarg_value,
    unary_operand,
    from sigma::compiler::features::expressions::ast
];

mut G_pf_grow: i64 = 0; // 1 when the fixed point pass added a secret

// constant_time: the secret symbols, [handle] lists
mut G_ct_val: i64  = 0; // value is secret
mut G_ct_nval: i64 = 0;
mut G_ct_mem: i64  = 0; // what it points at is secret
mut G_ct_nmem: i64 = 0;
mut G_ct_cap: i64  = 0;

// a function starts with no secrets
func ct_reset[] {
    set G_ct_nval = 0;
    set G_ct_nmem = 0;
}

// did the fixed point pass add a secret since ct_grow_clear?
func ct_grew[] return[i64] {
    return G_pf_grow;
}

func ct_grow_clear[] {
    set G_pf_grow = 0;
}

// ── secrets (constant_time) ─────────────────────────────────────────────

func ct_has[list: i64, cnt: i64, s: i64] return[i64] {
    @unsafe {
        mut i: i64 = 0;
        limit[i < cnt][i +%= 1] {
            if[deref[bitcast[list +% i *% 8, rawptr], i64] == s] {
                return 1;
            };
        };
    };
    return 0;
}

func ct_grow[] {
    @unsafe {
        if[G_ct_nval < G_ct_cap && G_ct_nmem < G_ct_cap] {
            return;
        };
        expr nc    = G_ct_cap *% 2 +% 64;
        expr nv    = fe_alloc[nc *% 8];
        expr nm    = fe_alloc[nc *% 8];
        mut i: i64 = 0;
        limit[i < G_ct_nval][i +%= 1] {
            set deref[bitcast[nv +% i *% 8, rawptr], i64] = deref[bitcast[G_ct_val +% i *% 8, rawptr], i64];
        };
        set i = 0;
        limit[i < G_ct_nmem][i +%= 1] {
            set deref[bitcast[nm +% i *% 8, rawptr], i64] = deref[bitcast[G_ct_mem +% i *% 8, rawptr], i64];
        };
        set G_ct_val = nv;
        set G_ct_mem = nm;
        set G_ct_cap = nc;
    };
}

func ct_add_val[s: i64] {
    if[s == 0 || ct_has[G_ct_val, G_ct_nval, s] == 1] {
        return;
    };
    ct_grow[];
    @unsafe {
        set deref[bitcast[G_ct_val +% G_ct_nval *% 8, rawptr], i64] = s;
    };
    set G_ct_nval += 1;
    set G_pf_grow = 1;
}

func ct_add_mem[s: i64] {
    if[s == 0 || ct_has[G_ct_mem, G_ct_nmem, s] == 1] {
        return;
    };
    ct_grow[];
    @unsafe {
        set deref[bitcast[G_ct_mem +% G_ct_nmem *% 8, rawptr], i64] = s;
    };
    set G_ct_nmem += 1;
    set G_pf_grow = 1;
}

// a type whose value is a scalar (its secrecy is the value's); otherwise
// the value is an address and length, and the secret is what it reaches
func ct_scalar_ty[t: i64] return[i64] {
    if[t == 0] {
        return 1;
    };
    expr k = as_ty[t].kind;
    return (k == TY_INT || k == TY_BOOL || k == TY_CHAR || k == TY_F32 || k == TY_F64) as i64;
}

// the frame symbol an identifier names, or 0
func ct_ident_sym[n: i64] return[i64] {
    if[n == 0 || node_kind[n] != N_IDENT] {
        return 0;
    };
    expr s = node_e[n];
    if[s == 0] {
        return 0;
    };
    expr k = as_sym[s].kind;
    if[k == SK_LOCAL || k == SK_PARAM] {
        return s;
    };
    return 0;
}

// is the value of expression n secret?
func ct_val[n: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    expr k = node_kind[n];
    if[k == N_IDENT] {
        return ct_has[G_ct_val, G_ct_nval, ct_ident_sym[n]];
    };
    if[k == N_MEMBER] {
        expr f = node_f[n];
        if[f == AK_LEN] {
            return 0;
        };
        if[f == AK_FIELD] {
            // a field: of a secret value, or loaded from secret memory
            return (ct_val[member_object[n]] == 1 || ct_mem[member_object[n]] == 1) as i64;
        };
        return 0;
    };
    if[k == N_APPLY] {
        expr f = node_f[n];
        if[f == AK_LEN || f == AK_SIZEOF] {
            return 0;
        };
        if[f == AK_INDEX] {
            expr b = apply_callee[n];
            return (ct_val[b] == 1 || ct_mem[b] == 1 || ct_list_val[apply_args[n]] == 1) as i64;
        };
        if[f == AK_CALL || f == AK_OPCALL] {
            // a call's result is secret when an argument is (or the receiver)
            if[ct_list_val[apply_args[n]] == 1 || ct_list_mem[apply_args[n]] == 1] {
                return 1;
            };
            expr c = apply_callee[n];
            if[c != 0 && node_kind[c] == N_MEMBER] {
                return (ct_val[member_object[c]] == 1 || ct_mem[member_object[c]] == 1) as i64;
            };
            return 0;
        };
        return ct_list_val[apply_args[n]];
    };
    if[k == N_DEREF] {
        // a load: secret when the address or what it points at is
        return (ct_val[node_a[n]] == 1 || ct_mem[node_a[n]] == 1) as i64;
    };
    if[k == N_BINARY] {
        return (ct_val[binary_lhs[n]] == 1 || ct_val[binary_rhs[n]] == 1) as i64;
    };
    if[k == N_UNARY] {
        return ct_val[unary_operand[n]];
    };
    if[k == N_AS || k == N_TRY || k == N_EXPRSTMT] {
        return ct_val[node_a[n]];
    };
    if[k == N_ADDR] {
        return 0;
    };
    if[k == N_TUPLE || k == N_ARRAYLIT] {
        return ct_list_val[arraylit_elements[n]];
    };
    if[k == N_NAMEDARG] {
        return ct_val[namedarg_value[n]];
    };
    if[k == N_CATCH] {
        return ct_val[catch_operand[n]];
    };
    return 0;
}

// does expression n reach secret memory (a pointer, slice, array or store
// derived from one whose contents are secret)?
func ct_mem[n: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    expr k = node_kind[n];
    if[k == N_IDENT] {
        return ct_has[G_ct_mem, G_ct_nmem, ct_ident_sym[n]];
    };
    if[k == N_MEMBER] {
        return ct_mem[member_object[n]];
    };
    if[k == N_APPLY && (node_f[n] == AK_INDEX || node_f[n] == AK_SLICE)] {
        return ct_mem[apply_callee[n]];
    };
    if[k == N_APPLY && (node_f[n] == AK_CALL || node_f[n] == AK_OPCALL)] {
        return ct_list_mem[apply_args[n]];
    };
    if[k == N_BINARY] {
        return (ct_mem[binary_lhs[n]] == 1 || ct_mem[binary_rhs[n]] == 1) as i64;
    };
    if[k == N_ADDR || k == N_AS || k == N_DEREF || k == N_UNARY] {
        return ct_mem[node_a[n]];
    };
    if[k == N_NAMEDARG] {
        return ct_mem[namedarg_value[n]];
    };
    return 0;
}

func ct_list_val[first: i64] return[i64] {
    mut x: i64 = first;
    limit[x != 0] {
        if[ct_val[x] == 1] {
            return 1;
        };
        set x = node_next[x];
    };
    return 0;
}

func ct_list_mem[first: i64] return[i64] {
    mut x: i64 = first;
    limit[x != 0] {
        if[ct_mem[x] == 1] {
            return 1;
        };
        set x = node_next[x];
    };
    return 0;
}

// the symbol a place is rooted at (x, x.f, x[i], deref[x ...]), or 0
func ct_place_root[n: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    expr k = node_kind[n];
    if[k == N_IDENT] {
        return ct_ident_sym[n];
    };
    if[k == N_MEMBER] {
        return ct_place_root[member_object[n]];
    };
    if[k == N_APPLY && node_f[n] == AK_INDEX] {
        return ct_place_root[apply_callee[n]];
    };
    if[k == N_DEREF || k == N_AS || k == N_ADDR || k == N_UNARY] {
        return ct_place_root[node_a[n]];
    };
    if[k == N_BINARY] {
        expr l = ct_place_root[binary_lhs[n]];
        if[l != 0] {
            return l;
        };
        return ct_place_root[binary_rhs[n]];
    };
    return 0;
}

// a value flows into symbol s: it becomes secret as the value is
func ct_flow[s: i64, v: i64] {
    if[s == 0 || v == 0] {
        return;
    };
    if[ct_val[v] == 1] {
        ct_add_val[s];
    };
    if[ct_mem[v] == 1] {
        ct_add_mem[s];
    };
}

// set place = value: a secret stored through a place makes its root's
// memory secret (a plain local takes the value's secrecy)
func ct_store[place: i64, value: i64, aop: i64] {
    expr root = ct_place_root[place];
    if[root == 0] {
        return;
    };
    mut sec: i64 = ct_val[value];
    if[aop != 0 && aop != T_EQ && ct_val[place] == 1] {
        set sec = 1;
    };
    if[node_kind[place] == N_IDENT] {
        if[sec == 1] {
            ct_add_val[root];
        };
        if[ct_mem[value] == 1] {
            ct_add_mem[root];
        };
        return;
    };
    if[sec == 1] {
        ct_add_mem[root];
    };
}
