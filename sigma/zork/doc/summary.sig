/*
 * zork/doc/summary — a module as a paragraph of English (zx_module_summary).
 */

use[F_PRIVATE from defs];
use[N_FUNC, N_IDENT, N_OPDECL, N_STORE from syntax];
use[buf_byte, buf_cstr, buf_data, buf_len, buf_mem, buf_new, cstr_addr, cstr_len, range_is from rt];
use[node_a, node_b, node_c, node_flags, node_kind, node_next from node];
use[SDQ_OWN from sigma::zork::sigdecl::kinds];
use[zm_count from sigma::zork::morph];
use[zn_mention, zn_reset, zn_topic from sigma::zork::nlg::refer];
use[
    zc_adverb,
    zc_clause,
    zc_complement,
    zc_coord,
    zc_coord_add,
    zc_entity,
    zc_flag,
    zc_front,
    zc_ident,
    zc_name,
    zc_object,
    zc_plural,
    zc_poss,
    from sigma::zork::nlg::clause
];
use[as_plan, zp_add, zp_clause, zp_count, zp_rel from sigma::zork::nlg::plan];
use[
    zx_attr_is,
    zx_begin,
    zx_clauses,
    zx_finish,
    zx_kind_word,
    zx_member_names,
    zx_message,
    zx_params_of_mode,
    zx_said,
    zx_said_nothing,
    from sigma::zork::doc::describe
];

const CL_PASSIVE: i64 = 2;
const R_AND: i64      = 11;

/*
 * ── the module summary ──────────────────────────────────────────────────
 *
 *   It is built around one store, Ring, with two operations. Of its four
 *   functions, fill and median carry contracts, ct_eq runs in constant time,
 *   and take consumes its argument. It also defines one error set, RingError.
 *
 * The module is the entity, already in focus (its header comes first), so
 * the paragraph says "It". A function is named for what stands out about
 * it: contracts, a constant-time profile, an owned parameter.
 */

// "four functions", "one store" into b
func counted[b: i64, n: i64, one_text: cstr, many_text: cstr] {
    zm_count[b, n, 0];
    buf_byte[b, 32];
    if[n == 1] {
        buf_cstr[b, one_text];
    } else {
        buf_cstr[b, many_text];
    };
}

// is item n described (a declaration; private only with all)?
func summary_shown[n: i64, all: i64] return[i64] {
    if[zx_kind_word[n] == null] {
        return 0;
    };
    return (all == 1 || (node_flags[n] & F_PRIVATE) == 0) as i64;
}

func has_clause[n: i64, w_text: cstr] return[i64] {
    mut c: i64 = zx_clauses[n];
    limit[c != 0][c = node_next[c]] {
        if[zx_attr_is[c, w_text] == 1] {
            return 1;
        };
    };
    return 0;
}

func has_profile[n: i64, w_text: cstr] return[i64] {
    mut c: i64 = zx_clauses[n];
    limit[c != 0][c = node_next[c]] {
        if[zx_attr_is[c, "profile"] == 1] {
            mut e: i64 = node_c[c];
            limit[e != 0][e = node_next[e]] {
                if[node_kind[e] == N_IDENT && range_is[node_a[e], node_b[e], w_text] == 1] {
                    return 1;
                };
            };
        };
    };
    return 0;
}

// the functions with a trait (1 contracts, 2 constant time, 3 an owned
// parameter) as a coordination, or 0 when none has it
func with_trait[items: i64, all: i64, trait: i64] return[i64] {
    mut names: i64 = 0;
    mut it: i64    = items;
    limit[it != 0][it = node_next[it]] {
        if[summary_shown[it, all] == 1 && node_kind[it] == N_FUNC] {
            mut yes: i64 = 0;
            if[trait == 1] {
                set yes = (has_clause[it, "pre"] == 1 || has_clause[it, "post"] == 1) as i64;
            } elif[trait == 2] {
                set yes = has_profile[it, "constant_time"];
            } else {
                set yes = (zx_params_of_mode[buf_new[32], it, SDQ_OWN] > 0) as i64;
            };
            if[yes == 1] {
                if[names == 0] {
                    set names = zc_coord[cstr_addr["and"], 3];
                };
                zc_coord_add[names, zc_ident[node_a[it], node_b[it]]];
            };
        };
    };
    return names;
}

// "one error set, RingError" / "two constants, A and B": the items of kind
// word w as a noun phrase, or 0
func kind_np[items: i64, all: i64, w_text: cstr, one_text: cstr, many_text: cstr] return[i64] {
    expr t       = buf_new[64];
    expr names   = buf_new[64];
    mut cnt: i64 = 0;
    mut it: i64  = items;
    limit[it != 0][it = node_next[it]] {
        if[summary_shown[it, all] == 1 && cstr_eq_text[zx_kind_word[it], w_text] == 1] {
            set cnt +%= 1;
        };
    };
    if[cnt == 0] {
        return 0;
    };
    mut k: i64 = 0;
    set it     = items;
    limit[it != 0][it = node_next[it]] {
        if[summary_shown[it, all] == 1 && cstr_eq_text[zx_kind_word[it], w_text] == 1] {
            if[k > 0 && k +% 1 == cnt] {
                buf_cstr[names, " and "];
            } elif[k > 0] {
                buf_cstr[names, ", "];
            };
            buf_mem[names, node_a[it], node_b[it]];
            set k +%= 1;
        };
    };
    counted[t, cnt, one_text, many_text];
    if[cnt <= 6] {
        buf_cstr[t, ", "];
        buf_mem[t, buf_data[names], buf_len[names]];
    };
    return zc_name[buf_data[t], buf_len[t]];
}

func cstr_eq_text[a: cstr, w_text: cstr] return[i64] {
    if[a == null] {
        return 0;
    };
    expr n = cstr_len[w_text];
    return (cstr_len[a] == n && range_is[cstr_addr[a], n, w_text] == 1) as i64;
}

// the module summary paragraph for items (the program's items) into b:
// mp/mn the module's name; all 1 when private declarations are shown
export func zx_module_summary[b: i64, items: i64, all: i64, mp: i64, mn: i64] {
    zn_reset[];
    expr ent = zx_begin[mp, mn];
    zn_mention[ent, 1]; // the header named it: it is in focus
    zn_topic[ent];
    mut nf: i64    = 0;
    mut ns: i64    = 0;
    mut npriv: i64 = 0;
    mut st: i64    = 0;
    mut it: i64    = items;
    limit[it != 0][it = node_next[it]] {
        if[zx_kind_word[it] != null && all == 0 && (node_flags[it] & F_PRIVATE) != 0] {
            set npriv +%= 1;
        };
        if[summary_shown[it, all] == 1] {
            if[node_kind[it] == N_FUNC] {
                set nf +%= 1;
            } elif[node_kind[it] == N_STORE] {
                set ns +%= 1;
                set st = it;
            };
        };
    };
    // the stores
    if[ns == 1] {
        expr t = buf_new[96];
        buf_cstr[t, "built around one store, "];
        buf_mem[t, node_a[st], node_b[st]];
        expr no = zx_member_names[buf_new[64], st, N_OPDECL];
        if[no > 0] {
            buf_cstr[t, ", with "];
            counted[t, no, "operation", "operations"];
        };
        expr c = zx_said["be"];
        zc_complement[c, buf_data[t], buf_len[t]];
        zx_message["summary", zp_clause[c]];
    } elif[ns > 1] {
        expr c = zx_said["declare"];
        zc_object[c, kind_np[items, all, "store", "store", "stores"]];
        zx_message["summary", zp_clause[c]];
    };
    // the functions, by what stands out
    if[nf > 0] {
        expr traits = zp_rel[R_AND];
        expr ct     = with_trait[items, all, 1];
        expr tt     = with_trait[items, all, 2];
        expr ot     = with_trait[items, all, 3];
        if[ct != 0] {
            expr c = zc_clause[ct, cstr_addr["carry"], 5];
            zc_object[c, zc_name[cstr_addr["contracts"], 9]];
            zp_add[traits, zp_clause[c]];
        };
        if[tt != 0] {
            expr c = zc_clause[tt, cstr_addr["run"], 3];
            zc_complement[c, cstr_addr["in constant time"], 16];
            zp_add[traits, zp_clause[c]];
        };
        if[ot != 0] {
            expr c = zc_clause[ot, cstr_addr["consume"], 7];
            zc_complement[c, cstr_addr["an owned argument"], 17];
            zp_add[traits, zp_clause[c]];
        };
        expr fb = buf_new[64];
        if[zp_count[traits] > 0] {
            buf_cstr[fb, "Of its "];
            counted[fb, nf, "function", "functions"];
            zc_front[as_plan[as_plan[traits].first].cl, buf_data[fb], buf_len[fb]];
            zx_message["decls", traits];
        } else {
            expr c = zx_said["declare"];
            zc_object[c, kind_np[items, all, "func", "function", "functions"]];
            zx_message["decls", zp_clause[c]];
        };
    };
    // everything else, in one clause
    expr rest   = zc_coord[cstr_addr["and"], 3];
    mut nr: i64 = 0;
    expr e1     = kind_np[items, all, "errset", "error set", "error sets"];
    expr e2     = kind_np[items, all, "const", "constant", "constants"];
    expr e3     = kind_np[items, all, "type", "type", "types"];
    expr e4     = kind_np[items, all, "expr", "binding", "bindings"];
    if[e1 != 0] { zc_coord_add[rest, e1]; set nr +%= 1; };
    if[e2 != 0] { zc_coord_add[rest, e2]; set nr +%= 1; };
    if[e3 != 0] { zc_coord_add[rest, e3]; set nr +%= 1; };
    if[e4 != 0] { zc_coord_add[rest, e4]; set nr +%= 1; };
    if[nr > 0] {
        expr c = zx_said["define"];
        if[ns > 0 || nf > 0] {
            zc_adverb[c, cstr_addr["also"], 4];
        };
        zc_object[c, rest];
        zx_message["extras", zp_clause[c]];
    };
    if[npriv > 0] {
        // passive: "Its private declarations are left out."
        expr c = zc_clause[0, cstr_addr["leave out"], 9];
        zc_object[c, zc_plural[zc_poss[zc_entity[ent], cstr_addr["private declarations"], 20]]];
        zc_flag[c, CL_PASSIVE];
        zx_message["extras", zp_clause[c]];
    };
    if[zx_said_nothing[] == 1] {
        expr c = zx_said["declare"];
        zc_object[c, zc_name[cstr_addr["nothing public"], 14]];
        zx_message["summary", zp_clause[c]];
    };
    zx_finish[b, "module"];
}
