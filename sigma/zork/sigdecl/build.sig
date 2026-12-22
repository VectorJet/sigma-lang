/*
 * zork/sigdecl/build — the sigdecl model from the compiler's parse.
 *
 * sd_from_item[n] reads one top-level item (a binding, function, store,
 * constant or type alias) as the frontend's parser left it, and sd_from_type[t]
 * one type node. The parser is the only grammar: what sigdecl explains is
 * exactly what the compiler read, qualifiers (own, mut, inout) included,
 * which the resolved type ids drop.
 */

// a type name: the built-in integer widths, else a primitive or a name
use[
    F_COMPTIME,
    F_EFFECT,
    F_EXPORT,
    F_FOREIGN,
    F_ISOLATED,
    F_MUT,
    F_PRED,
    F_PUBLIC,
    F_PURE,
    F_RAW,
    F_READONLY,
    F_UNSAFE,
    T_BANG,
    from defs
];
use[
    KW_INOUT,
    KW_ISOLATED,
    KW_MUT,
    KW_NOESCAPE,
    KW_OWN,
    N_APPLY,
    N_BINARY,
    N_BIND,
    N_CHAR,
    N_CONST,
    N_FIELD,
    N_FLOAT,
    N_FUNC,
    N_IDENT,
    N_INT,
    N_MEMBER,
    N_OPDECL,
    N_PARAM,
    N_STORE,
    N_STR,
    N_TRY,
    N_TYPEDEF,
    N_TYPEFUNC,
    N_TYPEUNION,
    N_UNARY,
    from syntax
];
use[
    SDF_COMPTIME,
    SDF_EFFECT,
    SDF_EXPORT,
    SDF_FOREIGN,
    SDF_GENERIC,
    SDF_INIT,
    SDF_ISOLATED,
    SDF_MUT,
    SDF_OP,
    SDF_PRED,
    SDF_PUBLIC,
    SDF_PURE,
    SDF_READONLY,
    SDF_SIGNED,
    SDF_UNSAFE,
    SDQ_INOUT,
    SDQ_ISOLATED,
    SDQ_MUT,
    SDQ_NOESCAPE,
    SDQ_OWN,
    SDT_APPLY,
    SDT_ARRAY,
    SDT_CLOSURE,
    SDT_FUNC,
    SDT_INT,
    SDT_LIT,
    SDT_NAMED,
    SDT_OPTION,
    SDT_PRIM,
    SDT_PTR,
    SDT_QUAL,
    SDT_RANGE,
    SDT_RESULT,
    SDT_SLICE,
    SDT_UNION,
    SDT_UNKNOWN,
    SD_ALIAS,
    SD_BINDING,
    SD_CONST,
    SD_FIELD,
    SD_FUNC,
    SD_PARAM,
    SD_STORE,
    from kinds
];
use[buf_cstr, buf_cstr_copy, buf_len, buf_mem, buf_new, byte_of, cstr_at, range_is, str_of from rt];
use[node_a, node_b, node_c, node_d, node_f, node_flags, node_kind, node_next from node];
use[sym_some from records];
use[
    sd_name,
    sd_name_len,
    sd_new,
    sd_set_a,
    sd_set_b,
    sd_set_c,
    sd_set_flags,
    sd_set_name,
    sd_set_next,
    from sigma::zork::sigdecl::model
];
use[lookup from sigma::compiler::infrastructure::types::scope];
use[effect_clause, effect_entries from sigma::compiler::features::effects::ast];
use[member_name, member_name_len from sigma::compiler::features::expressions::ast];
use[sd_set_effects from sigma::zork::sigdecl::model];

// is s a primitive type name?
func is_prim_name[s: str] return[i64] {
    return match s {
        "bool" => 1,
        "char" => 1,
        "f32" => 1,
        "f64" => 1,
        "str" => 1,
        "cstr" => 1,
        "rawptr" => 1,
        "voidptr" => 1,
        "void" => 1,
        "any" => 1,
        "byte" => 1,
        "bit" => 1,
        _ => 0,
    };
}

func sd_type_ident[n: i64] return[i64] {
    expr p     = node_a[n];
    expr len   = node_b[n];
    mut r: i64 = 0;
    if[len >= 2 && len <= 4 && (byte_of[p] == 105 || byte_of[p] == 117)] {
        // i8 .. i64, u8 .. u64 (and u1)
        mut bits: i64 = 0;
        mut ok: i64   = 1;
        mut i: i64    = 1;
        limit[i < len][i +%= 1] {
            expr c = byte_of[p +% i];
            if[c < 48 || c > 57] {
                set ok = 0;
            };
            set bits = bits *% 10 +% (c -% 48);
        };
        if[ok == 1] {
            set r = sd_new[SDT_INT];
            sd_set_c[r, bits];
            if[byte_of[p] == 105] {
                sd_set_flags[r, SDF_SIGNED];
            };
            sd_set_name[r, cstr_at[p], len];
            return r;
        };
    };
    if[range_is[p, len, "int"] == 1] {
        set r = sd_new[SDT_INT];
        sd_set_c[r, 64];
        sd_set_flags[r, SDF_SIGNED];
        sd_set_name[r, cstr_at[p], len];
        return r;
    };
    if[is_prim_name[str_of[p, len]] == 1] {
        set r = sd_new[SDT_PRIM];
    } else {
        set r = sd_new[SDT_NAMED];
    };
    sd_set_name[r, cstr_at[p], len];
    return r;
}

// the list of type records for the node list starting at n
func sd_type_list[n: i64] return[i64] {
    mut head: i64 = 0;
    mut tail: i64 = 0;
    mut it: i64   = n;
    limit[it != 0] {
        expr r = sd_from_type[it];
        if[tail == 0] {
            set head = r;
        } else {
            sd_set_next[tail, r];
        };
        set tail = r;
        set it   = node_next[it];
    };
    return head;
}

// a literal argument (an array count, a range bound)
func sd_lit[n: i64] return[i64] {
    expr r = sd_new[SDT_LIT];
    if[node_kind[n] == N_INT || node_kind[n] == N_IDENT || node_kind[n] == N_FLOAT || node_kind[n] == N_STR || node_kind[n] == N_CHAR] {
        sd_set_name[r, cstr_at[node_a[n]], node_b[n]];
    } elif[node_kind[n] == N_UNARY && node_b[n] != 0 && node_kind[node_b[n]] == N_INT] {
        // -5: kept as written
        sd_set_name[r, cstr_at[node_a[node_b[n]] -% 1], node_b[node_b[n]] +% 1];
    } else {
        sd_set_name[r, "?", 1];
    };
    return r;
}

// a binding's initial value when it is a literal or a name (kept as written
// for the printer), else 0
func sd_init_lit[n: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    expr k = node_kind[n];
    if[k == N_INT || k == N_FLOAT || k == N_STR || k == N_CHAR || k == N_IDENT || (k == N_UNARY && node_b[n] != 0 && node_kind[node_b[n]] == N_INT)] {
        return sd_lit[n];
    };
    return 0;
}

// ptr[T] slice[T] array[T, N] int[lo, hi] and generic applications
func sd_type_apply[n: i64] return[i64] {
    expr callee = node_a[n];
    expr args   = node_b[n];
    mut r: i64  = 0;
    if[callee == 0 || node_kind[callee] != N_IDENT] {
        return sd_new[SDT_UNKNOWN];
    };
    expr p   = node_a[callee];
    expr len = node_b[callee];
    if[range_is[p, len, "ptr"] == 1 && args != 0] {
        set r = sd_new[SDT_PTR];
        sd_set_a[r, sd_from_type[args]];
        return r;
    };
    if[range_is[p, len, "slice"] == 1 && args != 0] {
        set r = sd_new[SDT_SLICE];
        sd_set_a[r, sd_from_type[args]];
        return r;
    };
    if[range_is[p, len, "array"] == 1 && args != 0 && node_next[args] != 0] {
        set r = sd_new[SDT_ARRAY];
        sd_set_a[r, sd_from_type[args]];
        expr cnt = sd_lit[node_next[args]];
        sd_set_name[r, cstr_at[sd_name[cnt]], sd_name_len[cnt]];
        return r;
    };
    if[range_is[p, len, "int"] == 1 && args != 0 && node_next[args] != 0] {
        set r   = sd_new[SDT_RANGE];
        expr lo = sd_lit[args];
        sd_set_name[r, cstr_at[sd_name[lo]], sd_name_len[lo]];
        sd_set_c[r, sd_lit[node_next[args]]];
        return r;
    };
    set r = sd_new[SDT_APPLY];
    sd_set_name[r, cstr_at[p], len];
    sd_set_b[r, sd_type_list[args]];
    return r;
}

export func sd_from_type[n: i64] return[i64] {
    mut r: i64 = 0;
    if[n == 0] {
        return 0;
    };
    expr k = node_kind[n];
    if[k == N_IDENT] {
        return sd_type_ident[n];
    };
    if[k == N_APPLY] {
        return sd_type_apply[n];
    };
    if[k == N_UNARY] {
        expr qk    = node_a[n];
        mut q: i64 = 0;
        if[qk == KW_OWN] {
            set q = SDQ_OWN;
        } elif[qk == KW_MUT] {
            set q = SDQ_MUT;
        } elif[qk == KW_INOUT] {
            set q = SDQ_INOUT;
        } elif[qk == KW_NOESCAPE] {
            set q = SDQ_NOESCAPE;
        } elif[qk == KW_ISOLATED] {
            set q = SDQ_ISOLATED;
        };
        if[q == 0] {
            return sd_new[SDT_UNKNOWN];
        };
        set r = sd_new[SDT_QUAL];
        sd_set_c[r, q];
        sd_set_a[r, sd_from_type[node_b[n]]];
        return r;
    };
    if[k == N_TRY] {
        // T? : an optional
        set r = sd_new[SDT_OPTION];
        sd_set_a[r, sd_from_type[node_a[n]]];
        return r;
    };
    if[k == N_BINARY && node_a[n] == T_BANG] {
        // T!E : a result
        set r = sd_new[SDT_RESULT];
        sd_set_a[r, sd_from_type[node_b[n]]];
        sd_set_b[r, sd_from_type[node_c[n]]];
        return r;
    };
    if[k == N_MEMBER] {
        // errors::CoreError: a name with its path, kept as written
        set r    = sd_new[SDT_NAMED];
        expr obj = node_a[n];
        if[obj != 0 && node_kind[obj] == N_IDENT && node_b[n] +% node_c[n] > node_a[obj]] {
            sd_set_name[r, cstr_at[node_a[obj]], node_b[n] +% node_c[n] -% node_a[obj]];
        } else {
            sd_set_name[r, cstr_at[node_b[n]], node_c[n]];
        };
        return r;
    };
    if[k == N_TYPEFUNC] {
        if[(node_flags[n] & F_RAW) != 0] {
            set r = sd_new[SDT_CLOSURE];
        } else {
            set r = sd_new[SDT_FUNC];
        };
        sd_set_b[r, sd_type_list[node_a[n]]];
        sd_set_a[r, sd_from_type[node_b[n]]];
        return r;
    };
    if[k == N_TYPEUNION] {
        set r = sd_new[SDT_UNION];
        sd_set_b[r, sd_type_list[node_a[n]]];
        return r;
    };
    return sd_new[SDT_UNKNOWN];
}

// the function and binding modifiers the parser left in a node's flags
func sd_flags_of[n: i64] return[i64] {
    expr f     = node_flags[n];
    mut r: i64 = 0;
    if[(f & F_MUT) != 0] { set r = r | SDF_MUT; };
    if[(f & F_PUBLIC) != 0] { set r = r | SDF_PUBLIC; };
    if[(f & F_EXPORT) != 0] { set r = r | SDF_EXPORT; };
    if[(f & F_PURE) != 0] { set r = r | SDF_PURE; };
    if[(f & F_ISOLATED) != 0] { set r = r | SDF_ISOLATED; };
    if[(f & F_UNSAFE) != 0] { set r = r | SDF_UNSAFE; };
    if[(f & F_COMPTIME) != 0] { set r = r | SDF_COMPTIME; };
    if[(f & F_FOREIGN) != 0] { set r = r | SDF_FOREIGN; };
    if[(f & F_PRED) != 0] { set r = r | SDF_PRED; };
    if[(f & F_EFFECT) != 0] { set r = r | SDF_EFFECT; };
    if[(f & F_READONLY) != 0] { set r = r | SDF_READONLY; };
    return r;
}

// the entries of an effect clause as written, joined with commas
func effects_said[clause: i64] return[cstr] {
    if[clause == 0] {
        return null;
    };
    expr b     = buf_new[32];
    mut e: i64 = effect_entries[clause];
    limit[e != 0][e = node_next[e]] {
        if[buf_len[b] > 0] {
            buf_cstr[b, ", "];
        };
        effect_path[b, e];
    };
    return cstr_at[buf_cstr_copy[b]];
}

func effect_path[b: i64, e: i64] {
    if[node_kind[e] == N_MEMBER] {
        effect_path[b, node_a[e]];
        buf_cstr[b, "::"];
        buf_mem[b, member_name[e], member_name_len[e]];
    } elif[node_kind[e] == N_IDENT] {
        buf_mem[b, node_a[e], node_b[e]];
    };
}

// a named declaration record of kind k for node n (name in a, b)
func sd_named[k: i64, n: i64] return[i64] {
    expr r = sd_new[k];
    sd_set_name[r, cstr_at[node_a[n]], node_b[n]];
    return r;
}

// one function's parameters (the list starting at n)
func sd_params[n: i64] return[i64] {
    mut head: i64 = 0;
    mut tail: i64 = 0;
    mut it: i64   = n;
    limit[it != 0] {
        if[node_kind[it] == N_PARAM] {
            expr r     = sd_named[SD_PARAM, it];
            mut t: i64 = sd_from_type[node_c[it]];
            // inout / noescape / own written before the type: the parameter's mode
            expr md    = node_d[it];
            mut q: i64 = 0;
            if[md == KW_INOUT] {
                set q = SDQ_INOUT;
            } elif[md == KW_NOESCAPE] {
                set q = SDQ_NOESCAPE;
            } elif[md == KW_OWN] {
                set q = SDQ_OWN;
            };
            if[q != 0] {
                expr w = sd_new[SDT_QUAL];
                sd_set_c[w, q];
                sd_set_a[w, t];
                set t = w;
            };
            sd_set_a[r, t];
            if[tail == 0] {
                set head = r;
            } else {
                sd_set_next[tail, r];
            };
            set tail = r;
        };
        set it = node_next[it];
    };
    return head;
}

// a store's fields
func sd_fields[n: i64] return[i64] {
    mut head: i64 = 0;
    mut tail: i64 = 0;
    mut it: i64   = n;
    limit[it != 0] {
        if[node_kind[it] == N_FIELD] {
            expr r = sd_named[SD_FIELD, it];
            sd_set_a[r, sd_from_type[node_c[it]]];
            if[tail == 0] {
                set head = r;
            } else {
                sd_set_next[tail, r];
            };
            set tail = r;
        };
        set it = node_next[it];
    };
    return head;
}

// the model of one top-level item, or 0 for an item sigdecl does not read
export func sd_from_item[n: i64] return[i64] {
    mut r: i64 = 0;
    if[n == 0] {
        return 0;
    };
    expr k = node_kind[n];
    if[k == N_BIND] {
        set r = sd_named[SD_BINDING, n];
        sd_set_a[r, sd_from_type[node_c[n]]];
        mut f: i64 = sd_flags_of[n];
        if[node_d[n] != 0] {
            set f = f | SDF_INIT;
            sd_set_c[r, sd_init_lit[node_d[n]]];
        };
        sd_set_flags[r, f];
        return r;
    };
    if[k == N_PARAM] {
        // a parameter alone (Zork's `= decl:` row about it)
        expr ps = sd_params[n];
        if[ps != 0] {
            sd_set_next[ps, 0];
        };
        return ps;
    };
    if[k == N_CONST] {
        set r = sd_named[SD_CONST, n];
        sd_set_a[r, sd_from_type[node_c[n]]];
        sd_set_flags[r, sd_flags_of[n] | SDF_INIT];
        sd_set_c[r, sd_init_lit[node_d[n]]];
        return r;
    };
    if[k == N_TYPEDEF] {
        set r = sd_named[SD_ALIAS, n];
        sd_set_a[r, sd_from_type[node_c[n]]];
        sd_set_flags[r, sd_flags_of[n]];
        return r;
    };
    if[k == N_STORE] {
        set r = sd_named[SD_STORE, n];
        sd_set_b[r, sd_fields[node_c[n]]];
        sd_set_flags[r, sd_flags_of[n]];
        return r;
    };
    if[k == N_FUNC || k == N_OPDECL] {
        set r = sd_named[SD_FUNC, n];
        sd_set_effects[r, effects_said[effect_clause[n]]];
        sd_set_b[r, sd_params[node_c[n]]];
        sd_set_a[r, sd_from_type[node_d[n]]];
        mut f: i64 = sd_flags_of[n];
        if[node_f[n] != 0] {
            set f = f | SDF_GENERIC;
        };
        if[k == N_OPDECL] {
            set f = f | SDF_OP;
        };
        sd_set_flags[r, f];
        return r;
    };
    return 0;
}

// the declaration node of the type or store the compiler knows as [p, n)
// (after sema; 0 when it is not known, as in `sigc decl`)
export func sd_symbol_decl[p: i64, n: i64] return[i64] {
    expr s = lookup[p, n, 0];
    if[!sym_some[s]] {
        return 0;
    };
    expr d = s.decl;
    if[d == 0 || (node_kind[d] != N_TYPEDEF && node_kind[d] != N_STORE)] {
        return 0;
    };
    return d;
}
