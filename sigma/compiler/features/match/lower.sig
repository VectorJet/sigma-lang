// features/match/lower — match in sigIL: a jump table for dense constant arms, a
// chain of tests otherwise; union matches test the tag and bind the payload.

use[F_RAW, TY_CHAR, TY_INT, TY_NULL, TY_PTR, TY_RAWPTR, TY_SLICE, TY_STR, TY_TUPLE, TY_UNION from defs];
use[
    N_APPLY,
    N_BLOCK,
    N_BREAK,
    N_CONTINUE,
    N_GUARD,
    N_HALT,
    N_IDENT,
    N_RANGE,
    N_RETURN,
    N_SET,
    N_TUPLE,
    N_TYPEUNION,
    N_WILD,
    from syntax
];
use[fe_alloc from rt];
use[node_a, node_b, node_c, node_e, node_flags, node_kind, node_next, node_ty, node_variant from node];
use[as_sym, as_ty, as_variant from records];
use[ty_bits, ty_i64, ty_is_agg, ty_signed from sigma::compiler::infrastructure::types::database];
use[tuple_offset, ty_is_result, union_tag_type from sigma::compiler::infrastructure::types::unions];
use[sema_const_value from sigma::compiler::infrastructure::sema::modules];
use[eval_const from sigma::compiler::features::comptime::check];
use[gen_block, gen_stmt from sigma::compiler::infrastructure::sigil::statements];
use[
    call_void0,
    e,
    ei,
    ev,
    gset_G_term,
    i2,
    iconv,
    iload,
    imm,
    ioffset,
    istore,
    jmp,
    jnz,
    label,
    ln,
    nl,
    place_label,
    slot,
    from sigma::compiler::infrastructure::sigil::emit
];
use[bind_snapshot, union_payload_ptr, union_tag, union_typed_addr from sigma::compiler::features::unions::lower];
use[coerce, gen_expr, gen_str_eq, gen_value_as from sigma::compiler::features::expressions::lower];
use[declare_local, gen_copy from sigma::compiler::features::bindings::lower];
use[fresh_payload, sym_slot from sigma::compiler::features::functions::lower];
use[apply_args, range_hi, range_lo from sigma::compiler::features::expressions::ast];
use[match_arms, match_scrutinee from sigma::compiler::features::match::ast];
use[typeunion_member from sigma::compiler::features::types::ast];

mut G_mt_n: i64   = 0; // match_plan: the number of table slots
mut G_mt_min: i64 = 0; // match_plan: the lowest value in the jump table

// is p a pattern that names one constant value (not a range, a wildcard
// or a binding)? its value is then G_cv
export func mt_const_pat[p: i64] return[i64] {
    expr k = node_kind[p];
    if[k == N_WILD || k == N_RANGE || k == N_TYPEUNION || k == N_TUPLE] {
        return 0;
    };
    if[k == N_IDENT && (node_flags[p] & F_RAW) != 0] {
        return 0;
    };
    return eval_const[p];
}

// a catch-all arm: _ or a binding
export func mt_default_pat[p: i64] return[i64] {
    expr k = node_kind[p];
    if[k == N_WILD || (k == N_IDENT && (node_flags[p] & F_RAW) != 0)] {
        return 1;
    };
    if[k == N_TUPLE] {
        mut x: i64 = node_a[p];
        limit[x != 0] {
            if[mt_default_pat[x] == 0] {
                return 0;
            };
            set x = node_next[x];
        };
        return 1;
    };
    return 0;
}

/*
 * Jump-table plan for a match (book 10.18). Applies when the scrutinee is
 * an integer or char of at most 64 bits, no arm has a guard or a range pattern,
 * every other pattern is a constant, there are at least 4 constant values,
 * and the values are dense (max - min <= 256, at least 25% of the slots).
 * Returns the table, one qword per slot holding the (1-based) arm that
 * owns that value or 0 for the default, with G_mt_min / G_mt_n set; 0 when
 * the match is lowered as a chain of tests.
 */
export func match_plan[s: i64, st: i64] return[i64] {
    @unsafe {
        if[(as_ty[st].kind != TY_INT && as_ty[st].kind != TY_CHAR) || ty_bits[st] > 64] {
            return 0;
        };
        mut nv: i64  = 0;
        mut arm: i64 = match_arms[s];
        limit[arm != 0] {
            if[node_b[arm] != 0] {
                return 0;
            };
            expr pat = node_a[arm];
            if[mt_default_pat[pat] == 1] {
                break;
            };
            if[node_kind[pat] == N_TYPEUNION] {
                mut alt: i64 = typeunion_member[pat];
                limit[alt != 0] {
                    if[mt_const_pat[alt] == 0] {
                        return 0;
                    };
                    set nv += 1;
                    set alt = node_next[alt];
                };
            } else {
                if[mt_const_pat[pat] == 0] {
                    return 0;
                };
                set nv += 1;
            };
            set arm = node_next[arm];
        };
        if[nv < 4] {
            return 0;
        };
        expr vals   = fe_alloc[nv *% 8];
        expr owner  = fe_alloc[nv *% 8];
        mut k: i64  = 0;
        mut ai: i64 = 0;
        set arm     = match_arms[s];
        limit[arm != 0] {
            expr pat = node_a[arm];
            if[mt_default_pat[pat] == 1] {
                break;
            };
            set ai += 1;
            if[node_kind[pat] == N_TYPEUNION] {
                mut alt: i64 = typeunion_member[pat];
                limit[alt != 0] {
                    mt_const_pat[alt];
                    set deref[bitcast[vals +% k *% 8, rawptr], i64]  = sema_const_value[];
                    set deref[bitcast[owner +% k *% 8, rawptr], i64] = ai;
                    set k += 1;
                    set alt = node_next[alt];
                };
            } else {
                mt_const_pat[pat];
                set deref[bitcast[vals +% k *% 8, rawptr], i64]  = sema_const_value[];
                set deref[bitcast[owner +% k *% 8, rawptr], i64] = ai;
                set k += 1;
            };
            set arm = node_next[arm];
        };
        mut lo: i64 = deref[bitcast[vals, rawptr], i64];
        mut hi: i64 = deref[bitcast[vals, rawptr], i64];
        mut j: i64  = 1;
        limit[j < nv][j +%= 1] {
            expr v = deref[bitcast[vals +% j *% 8, rawptr], i64];
            if[v < lo] { set lo = v; };
            if[v > hi] { set hi = v; };
        };
        // an unsigned 64-bit value past 2^63 reads as negative: keep it simple
        if[as_ty[st].kind == TY_INT && ty_signed[st] == 0 && lo < 0] {
            return 0;
        };
        expr span = hi -% lo;
        if[span < 0 || span > 256 || nv *% 4 < span +% 1] {
            return 0;
        };
        expr tab = fe_alloc[(span +% 1) *% 8];
        set j    = 0;
        limit[j <= span][j +%= 1] {
            set deref[bitcast[tab +% j *% 8, rawptr], i64] = 0;
        };
        set j = 0;
        limit[j < nv][j +%= 1] {
            expr slot_i = deref[bitcast[vals +% j *% 8, rawptr], i64] -% lo;
            if[deref[bitcast[tab +% slot_i *% 8, rawptr], i64] == 0] {
                set deref[bitcast[tab +% slot_i *% 8, rawptr], i64] = deref[bitcast[owner +% j *% 8, rawptr], i64];
            };
        };
        set G_mt_min = lo;
        set G_mt_n   = span +% 1;
        return tab;
    };
}

// switch idx, @default, @t0, @t1, ...: the sigIL jump table
export func jump_table[idx: i64, ldef: i64, tab: i64, n: i64, alab: i64] {
    @unsafe {
        ln[];
        e["switch "];
        ev[idx];
        e[", @L"];
        ei[ldef];
        mut j: i64 = 0;
        limit[j < n][j +%= 1] {
            expr owner = deref[bitcast[tab +% j *% 8, rawptr], i64];
            e[", @L"];
            if[owner == 0] {
                ei[ldef];
            } else {
                ei[deref[bitcast[alab +% (owner -% 1) *% 8, rawptr], i64]];
            };
        };
        nl[];
        gset_G_term[1];
    };
}

// match on an integer, char, or bool; as a value when want != 0
export func gen_match[s: i64, want: i64] return[i64] {
    @unsafe {
        expr st = node_e[s];
        if[as_ty[st].kind == TY_UNION] {
            return gen_match_union[s, want];
        };
        expr sv      = gen_value_as[match_scrutinee[s], st];
        mut res: i64 = 0;
        if[want != 0] {
            set res = slot[want];
        };
        expr lx = label[];
        // a dense match on constants dispatches through a jump table
        expr plan      = match_plan[s, st];
        mut alab: i64  = 0;
        mut lnone: i64 = 0;
        mut ai: i64    = 0;
        if[plan != 0] {
            expr tn       = G_mt_n;
            expr tmin     = G_mt_min;
            mut narm: i64 = 0;
            mut a0: i64   = match_arms[s];
            limit[a0 != 0] {
                set narm += 1;
                set a0 = node_next[a0];
            };
            set alab      = fe_alloc[narm *% 8];
            expr ld0      = label[];
            mut ldef: i64 = ld0;
            set a0        = match_arms[s];
            mut ak: i64   = 0;
            limit[a0 != 0] {
                expr al                                          = label[];
                set deref[bitcast[alab +% ak *% 8, rawptr], i64] = al;
                if[mt_default_pat[node_a[a0]] == 1 && ldef == ld0] {
                    set ldef = al;
                };
                set ak += 1;
                set a0 = node_next[a0];
            };
            if[ldef == ld0] {
                // no catch-all arm: the default edge reaches the halt below
                set lnone = ld0;
            };
            // the index: the value widened to 64 bits, less the lowest value
            mut wide: i64 = sv;
            if[as_ty[st].kind == TY_CHAR] {
                set wide = iconv["zext", st, sv, ty_i64[]];
            } elif[ty_bits[st] < 64] {
                if[ty_signed[st] == 1] {
                    set wide = iconv["sext", st, sv, ty_i64[]];
                } else {
                    set wide = iconv["zext", st, sv, ty_i64[]];
                };
            };
            expr idx = i2["sub", ty_i64[], wide, imm[ty_i64[], tmin]];
            jump_table[idx, ldef, plan, tn, alab];
        };
        mut arm: i64 = match_arms[s];
        limit[arm != 0] {
            expr pat       = node_a[arm];
            mut lthen: i64 = 0;
            mut lnext: i64 = 0;
            if[plan != 0] {
                set lthen = deref[bitcast[alab +% ai *% 8, rawptr], i64];
                set ai += 1;
            } else {
                set lthen = label[];
                set lnext = label[];
                gen_pattern_test[pat, st, sv, lthen, lnext];
            };
            place_label[lthen];
            if[node_kind[pat] == N_IDENT && (node_flags[pat] & F_RAW) != 0] {
                // a binding pattern
                expr bs = node_e[pat];
                declare_local[bs];
                istore[st, sv, sym_slot[as_sym[bs]]];
            };
            if[node_kind[pat] == N_TUPLE && as_ty[st].kind == TY_TUPLE] {
                gen_tuple_bindings[pat, st, sv];
            };
            if[node_b[arm] != 0] {
                expr g  = gen_expr[node_b[arm]];
                expr lg = label[];
                jnz[g, lg, lnext];
                place_label[lg];
            };
            expr body = node_c[arm];
            expr bk   = node_kind[body];
            if[bk == N_BLOCK] {
                gen_block[body];
            } elif[bk == N_SET || bk == N_RETURN || bk == N_BREAK || bk == N_CONTINUE || bk == N_HALT || bk == N_GUARD] {
                gen_stmt[body];
            } elif[want != 0] {
                if[ty_is_agg[want] == 1] {
                    gen_copy[res, gen_expr[body], want];
                } else {
                    istore[want, gen_value_as[body, want], res];
                };
            } else {
                gen_expr[body];
            };
            jmp[lx];
            if[plan == 0] {
                place_label[lnext];
            };
            set arm = node_next[arm];
        };
        // no arm matched (sema demands a _ arm for non-bool scrutinees)
        if[plan != 0 && lnone != 0] {
            // the table's default when no arm is a catch-all
            place_label[lnone];
        };
        call_void0["__sigma_halt"];
        ln[];
        e["halt\n"];
        gset_G_term[1];
        place_label[lx];
        if[want != 0] {
            if[ty_is_agg[want] == 1] {
                return res;
            };
            return iload[want, res];
        };
        return 0 -% 1;
    };
}

// jump to yes when the pattern matches the scrutinee value sv, else no
export func gen_pattern_test[pat: i64, st: i64, sv: i64, yes: i64, no: i64] {
    expr pk = node_kind[pat];
    if[pk == N_WILD || (pk == N_IDENT && (node_flags[pat] & F_RAW) != 0)] {
        jmp[yes];
        return;
    };
    if[pk == N_RANGE] {
        mut lo_cmp: cstr = "csge";
        mut hi_cmp: cstr = "csle";
        if[ty_signed[st] == 0 || as_ty[st].kind == TY_CHAR] {
            set lo_cmp = "cuge";
            set hi_cmp = "cule";
        };
        expr lmid = label[];
        if[range_lo[pat] != 0] {
            expr lo = gen_value_as[range_lo[pat], st];
            expr c1 = i2[lo_cmp, st, sv, lo];
            jnz[c1, lmid, no];
        } else {
            jmp[lmid];
        };
        place_label[lmid];
        if[range_hi[pat] != 0] {
            expr hi = gen_value_as[range_hi[pat], st];
            expr c2 = i2[hi_cmp, st, sv, hi];
            jnz[c2, yes, no];
        } else {
            jmp[yes];
        };
        return;
    };
    if[pk == N_TUPLE && as_ty[st].kind == TY_TUPLE] {
        // each slot against its element pattern, all must match
        mut i: i64 = 0;
        mut x: i64 = node_a[pat];
        mut m: i64 = as_ty[st].a;
        limit[x != 0 && m != 0] {
            expr mt  = as_ty[m].a;
            expr lok = label[];
            gen_pattern_test[x, mt, tuple_slot_value[st, sv, i], lok, no];
            place_label[lok];
            set i += 1;
            set x = node_next[x];
            set m = as_ty[m].b;
        };
        jmp[yes];
        return;
    };
    if[pk == N_TYPEUNION] {
        mut alt: i64 = typeunion_member[pat];
        limit[alt != 0] {
            expr lnext = label[];
            gen_pattern_test[alt, st, sv, yes, lnext];
            place_label[lnext];
            set alt = node_next[alt];
        };
        jmp[no];
        return;
    };
    expr pv = gen_value_as[pat, st];
    if[as_ty[st].kind == TY_STR || as_ty[st].kind == TY_SLICE] {
        // a str pattern: the bytes compare (book 10.9)
        jnz[gen_str_eq[sv, pv], yes, no];
        return;
    };
    expr c = i2["ceq", st, sv, pv];
    jnz[c, yes, no];
}

// slot i of the tuple at address sv: its address for an aggregate member,
// else its loaded value
export func tuple_slot_value[st: i64, sv: i64, i: i64] return[i64] {
    expr m = tuple_member_type[st, i];
    expr a = union_typed_addr[ioffset[sv, imm[ty_i64[], tuple_offset[st, i]]], m];
    if[ty_is_agg[m] == 1] {
        return a;
    };
    return iload[m, a];
}

export func tuple_member_type[st: i64, i: i64] return[i64] {
    mut m: i64 = as_ty[st].a;
    mut j: i64 = 0;
    limit[m != 0 && j < i] {
        set m = as_ty[m].b;
        set j += 1;
    };
    return as_ty[m].a;
}

// the bindings of a matched tuple pattern, nested tuples included
export func gen_tuple_bindings[pat: i64, st: i64, sv: i64] {
    mut i: i64 = 0;
    mut x: i64 = node_a[pat];
    limit[x != 0] {
        expr mt = tuple_member_type[st, i];
        if[node_kind[x] == N_IDENT && (node_flags[x] & F_RAW) != 0 && node_e[x] != 0] {
            expr bs = node_e[x];
            declare_local[bs];
            expr v = tuple_slot_value[st, sv, i];
            if[ty_is_agg[mt] == 1] {
                gen_copy[sym_slot[as_sym[bs]], v, mt];
            } else {
                istore[mt, v, sym_slot[as_sym[bs]]];
            };
        } elif[node_kind[x] == N_TUPLE && as_ty[mt].kind == TY_TUPLE] {
            gen_tuple_bindings[x, mt, tuple_slot_value[st, sv, i]];
        };
        set i += 1;
        set x = node_next[x];
    };
}

export func gen_match_union[s: i64, want: i64] return[i64] {
    expr st      = node_e[s];
    expr sv      = gen_expr[match_scrutinee[s]];
    expr tag     = union_tag[sv, st];
    expr stt     = union_tag_type[st];
    mut res: i64 = 0;
    if[want != 0] {
        set res = slot[want];
    };
    expr lx      = label[];
    mut arm: i64 = match_arms[s];
    limit[arm != 0] {
        expr pat   = node_a[arm];
        expr lthen = label[];
        expr lnext = label[];
        expr v     = node_variant[pat];
        if[node_kind[pat] == N_WILD || v == 0] {
            jmp[lthen];
        } else {
            expr c = i2["ceq", stt, tag, imm[stt, as_variant[v].discriminant]];
            jnz[c, lthen, lnext];
        };
        place_label[lthen];
        if[v != 0] {
            gen_variant_bindings[pat, v, sv, st, match_scrutinee[s]];
        } elif[node_kind[pat] == N_IDENT && (node_flags[pat] & F_RAW) != 0] {
            // a catch-all binding of the whole union
            if[ty_is_agg[st] == 1] {
                bind_snapshot[node_e[pat], sv];
            } else {
                declare_local[node_e[pat]];
                istore[st, sv, sym_slot[as_sym[node_e[pat]]]];
            };
        };
        if[node_b[arm] != 0] {
            expr g  = gen_expr[node_b[arm]];
            expr lg = label[];
            jnz[g, lg, lnext];
            place_label[lg];
        };
        expr body = node_c[arm];
        expr bk   = node_kind[body];
        if[bk == N_BLOCK] {
            gen_block[body];
        } elif[bk == N_SET || bk == N_RETURN || bk == N_BREAK || bk == N_CONTINUE || bk == N_HALT || bk == N_GUARD] {
            gen_stmt[body];
        } elif[want != 0] {
            if[ty_is_agg[want] == 1] {
                gen_copy[res, coerce[gen_expr[body], node_ty[body], want], want];
            } else {
                istore[want, gen_value_as[body, want], res];
            };
        } else {
            gen_expr[body];
        };
        jmp[lx];
        place_label[lnext];
        set arm = node_next[arm];
    };
    // exhaustive by construction: unreachable
    ln[];
    e["halt\n"];
    gset_G_term[1];
    place_label[lx];
    if[want != 0] {
        if[ty_is_agg[want] == 1] {
            return res;
        };
        return iload[want, res];
    };
    return 0 -% 1;
}

// payload snapshots for a matched variant's bindings
export func gen_variant_bindings[pat: i64, v: i64, sv: i64, st: i64, call: i64] {
    expr pay = as_variant[v].payload;
    if[pay == 0 || as_ty[pay].kind == TY_NULL] {
        return;
    };
    expr pp = union_payload_ptr[sv, st];
    if[node_kind[pat] == N_APPLY] {
        mut a: i64 = apply_args[pat];
        if[as_ty[pay].kind == TY_TUPLE] {
            mut i: i64 = 0;
            limit[a != 0] {
                if[node_kind[a] == N_IDENT && node_e[a] != 0] {
                    bind_snapshot[node_e[a], ioffset[pp, imm[ty_i64[], tuple_offset[pay, i]]]];
                };
                set i += 1;
                set a = node_next[a];
            };
            return;
        };
        if[a != 0 && node_kind[a] == N_IDENT && node_e[a] != 0] {
            if[ty_is_result[st] == 1 && v == as_ty[st].a && (as_ty[pay].kind == TY_PTR || as_ty[pay].kind == TY_RAWPTR)] {
                // the Ok pointer of a noalias call is a fresh object
                expr fs = slot[pay];
                istore[pay, fresh_payload[call, pp, pay], fs];
                bind_snapshot[node_e[a], fs];
            } else {
                bind_snapshot[node_e[a], pp];
            };
        };
        return;
    };
    if[node_e[pat] != 0] {
        // i64 => : the scrutinee's name is the payload here
        bind_snapshot[node_e[pat], pp];
    };
}
