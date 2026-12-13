/*
 * features/profiles/bits — what a function's resource profile is (book 17.9.3).
 *
 * The @profile[...] clauses on a function's clause list, and the named
 * profiles they mention (`profile name = [...]`, looked up in the module
 * that declares the function), become PROF_* bits on the function's flags
 * (PROF_SHIFT), once, the first time anything asks: its signature, a caller,
 * or its own body check. bounded_stack includes no_recursion.
 *
 * A leaf of the profile feature: contracts and comptime report the runtime
 * checks they insert through profile_runtime_check without the walker.
 */

use[
    F_PROFILED,
    F_PROFILE_DECL,
    NODE_SIZE,
    PROF_ALL,
    PROF_BOUNDED_STACK,
    PROF_CONSTANT_TIME,
    PROF_NO_ALLOC,
    PROF_NO_PANIC,
    PROF_NO_RECURSION,
    PROF_SHIFT,
    SK_CONST,
    from defs
];
use[N_ATTR, N_FUNC, N_OPDECL from syntax];
use[buf_cstr, buf_cstr_copy, buf_mem, buf_new, byte_at, cstr_addr, cstr_at, fe_alloc, fe_copy, range_is from rt];
use[list_append from sigma::compiler::infrastructure::parser::cursor];
use[
    node_a,
    node_b,
    node_c,
    node_con,
    node_con_at,
    node_d,
    node_flags,
    node_kind,
    node_next,
    node_set_flags,
    node_set_next,
    node_src,
    from node
];
use[sym_some, symbol from records];
use[zork_ref from sigma::zork::context];
use[sem_err from sigma::compiler::infrastructure::sema::report];
use[global_find_mod from sigma::compiler::infrastructure::types::scope];
use[const_init from sigma::compiler::features::declarations::ast];
use[func_params, param_name, param_name_len from sigma::compiler::features::functions::ast];
use[gget_G_fn from sigma::compiler::core::hooks];

// the bit of a built-in profile word, or 0
export func profile_word_bit[p: i64, n: i64] return[i64] {
    if[range_is[p, n, "no_alloc"] == 1] {
        return PROF_NO_ALLOC;
    };
    if[range_is[p, n, "no_panic"] == 1] {
        return PROF_NO_PANIC;
    };
    if[range_is[p, n, "no_recursion"] == 1] {
        return PROF_NO_RECURSION;
    };
    if[range_is[p, n, "bounded_stack"] == 1] {
        return PROF_BOUNDED_STACK;
    };
    if[range_is[p, n, "constant_time"] == 1] {
        return PROF_CONSTANT_TIME;
    };
    return 0;
}

// the names of the bits in b, comma-separated, into buffer m
export func profile_bit_names[m: i64, b: i64] {
    mut first: i64 = 1;
    mut k: i64     = 1;
    limit[k <= PROF_CONSTANT_TIME][k *= 2] {
        if[(b & k) != 0] {
            if[first == 0] {
                buf_cstr[m, ", "];
            };
            set first = 0;
            if[k == PROF_NO_ALLOC] {
                buf_cstr[m, "no_alloc"];
            } elif[k == PROF_NO_PANIC] {
                buf_cstr[m, "no_panic"];
            } elif[k == PROF_NO_RECURSION] {
                buf_cstr[m, "no_recursion"];
            } elif[k == PROF_BOUNDED_STACK] {
                buf_cstr[m, "bounded_stack"];
            } else {
                buf_cstr[m, "constant_time"];
            };
        };
    };
}

// a decimal number (a .sigi writes a named profile's folded bits), or -1
func profile_digits[p: i64, n: i64] return[i64] {
    if[n == 0] {
        return 0 -% 1;
    };
    mut v: i64 = 0;
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        expr c = byte_at[p, i];
        if[c < 48 || c > 57] {
            return 0 -% 1;
        };
        set v = v *% 10 +% (c -% 48);
    };
    return v & PROF_ALL;
}

// is name p[0, n) a parameter of fn?
func profile_is_param[fn: i64, p: i64, n: i64] return[i64] {
    mut q: i64 = func_params[fn];
    limit[q != 0] {
        if[param_name_len[q] == n && profile_same[cstr_addr[param_name[q]], p, n] == 1] {
            return 1;
        };
        set q = node_next[q];
    };
    return 0;
}

func profile_same[a: i64, b: i64, n: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        if[byte_at[a, i] != byte_at[b, i]] {
            return 0;
        };
    };
    return 1;
}

/*
 * The bits of an entry list (an @profile clause's or a named profile's),
 * names looked up in module m. fn is the function the clause is on (its
 * public[...] names must be its parameters), 0 for a named profile.
 */
export func profile_entries_bits[first: i64, m: i64, fn: i64, depth: i64] return[i64] {
    mut bits: i64 = 0;
    mut x: i64    = first;
    limit[x != 0] {
        expr p = node_a[x];
        expr n = node_b[x];
        expr w = profile_word_bit[p, n];
        expr v = profile_digits[p, n];
        if[w != 0] {
            set bits = bits | w;
        } elif[range_is[p, n, "public"] == 1] {
            if[fn == 0] {
                zork_ref["17.9.3"];
                sem_err[
                    "S118",
                    x,
                    "public[...] names parameters, so it goes on a function's @profile[...], not in a named profile",
                ];
            } else {
                mut q: i64 = node_d[x];
                limit[q != 0] {
                    if[profile_is_param[fn, node_a[q], node_b[q]] == 0] {
                        zork_ref["17.9.3"];
                        sem_err["S118", q, "public[...] names something that is not a parameter of this function"];
                    };
                    set q = node_next[q];
                };
            };
        } elif[v >= 0] {
            set bits = bits | v;
        } else {
            expr s = global_find_mod[m, p, n];
            if[sym_some[s] && s.kind == SK_CONST && s.decl != 0 && (node_flags[s.decl] & F_PROFILE_DECL) != 0 && depth < 32] {
                set bits = bits | profile_entries_bits[const_init[s.decl], s.module, 0, depth +% 1];
            } elif[sym_some[s] && s.kind == SK_CONST && s.decl != 0 && (node_flags[s.decl] & F_PROFILE_DECL) != 0] {
                zork_ref["17.9.3"];
                sem_err["S118", x, "a named profile includes itself"];
            } else {
                expr mb = buf_new[96];
                buf_cstr[mb, "'"];
                buf_mem[mb, p, n];
                buf_cstr[
                    mb,
                    "' is not a profile: no_alloc, no_panic, no_recursion, bounded_stack, constant_time, public[params], or a name declared `profile name = [...]`",
                ];
                zork_ref["17.9.3"];
                sem_err["S118", x, cstr_at[buf_cstr_copy[mb]]];
            };
        };
        set x = node_next[x];
    };
    if[(bits & PROF_BOUNDED_STACK) != 0] {
        set bits = bits | PROF_NO_RECURSION;
    };
    return bits;
}

// fn's @profile clause list entries (the first clause), or 0
export func profile_clause[fn: i64] return[i64] {
    mut c: i64 = node_con[fn];
    limit[c != 0] {
        if[node_kind[c] == N_ATTR && range_is[node_a[c], node_b[c], "profile"] == 1] {
            return c;
        };
        set c = node_next[c];
    };
    return 0;
}

// fn's profile bits (PROF_*), resolved the first time
export func profile_bits[fn: i64] return[i64] {
    if[fn == 0 || (node_kind[fn] != N_FUNC && node_kind[fn] != N_OPDECL)] {
        return 0;
    };
    expr f = node_flags[fn];
    if[(f & F_PROFILED) != 0] {
        return (f >> PROF_SHIFT) & PROF_ALL;
    };
    // marked first: a named profile that errs is reported once
    node_set_flags[fn, f | F_PROFILED];
    mut bits: i64 = 0;
    mut c: i64    = node_con[fn];
    limit[c != 0] {
        if[node_kind[c] == N_ATTR && range_is[node_a[c], node_b[c], "profile"] == 1] {
            set bits = bits | profile_entries_bits[node_c[c], node_src[fn], fn, 0];
        };
        set c = node_next[c];
    };
    node_set_flags[fn, node_flags[fn] | (bits << PROF_SHIFT)];
    return bits;
}

// a runtime check inserted into the function being checked (a contract
// left to run time): S121 when that function promised no_panic
export func profile_runtime_check[n: i64, what_text: cstr] {
    expr fn = gget_G_fn[];
    if[fn == 0 || (profile_bits[fn] & PROF_NO_PANIC) == 0] {
        return;
    };
    expr mb = buf_new[96];
    buf_cstr[mb, "A no_panic function cannot hold a runtime check: "];
    buf_cstr[mb, what_text];
    buf_cstr[mb, " (prove it, or drop the contract)"];
    zork_ref["17.9.3"];
    sem_err["S121", n, cstr_at[buf_cstr_copy[mb]]];
}

// a generic instance (reparsed from the declaration's own tokens, after
// its @profile clauses) gets the template's profile and clauses
export func profile_copy[src: i64, dst: i64] {
    expr bits = profile_bits[src];
    if[bits == 0 || dst == 0] {
        return;
    };
    mut c: i64 = node_con[src];
    limit[c != 0] {
        if[node_kind[c] == N_ATTR && range_is[node_a[c], node_b[c], "profile"] == 1] {
            expr cp = fe_alloc[NODE_SIZE];
            fe_copy[cp, c, NODE_SIZE];
            node_set_next[cp, 0];
            list_append[node_con_at[dst], cp];
        };
        set c = node_next[c];
    };
    node_set_flags[dst, node_flags[dst] | F_PROFILED | (bits << PROF_SHIFT)];
}
