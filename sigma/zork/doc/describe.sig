/*
 * zork/doc/describe — a declaration as a paragraph of English.
 *
 *   @profile[no_alloc, no_panic]
 *   pre[n > 0 && n <= cap]
 *   post[result >= 0]
 *   pure func fill[n: i64, cap: i64, noescape out: mut slice[u8]] return[i64] { ... }
 *
 *   fill is a pure function that takes n (a signed 64-bit integer), cap (a
 *   signed 64-bit integer) and out (a noescape, mutable slice of unsigned
 *   8-bit integers), and returns a signed 64-bit integer. It only borrows
 *   out: no pointer into it outlives the call. It requires that n is
 *   positive and at most cap, and it ensures that the result is at least 0.
 *   It never allocates and never panics.
 *
 * The first sentence is sigdecl's (zork/sigdecl/explain); the rest come from
 * what the parser attached to the declaration: parameter modes, the effect
 * level, pre/post clauses (zork/doc/verbal), @profile entries, a store's
 * invariants and ops. Each is a tagged message about the declaration (an
 * entity, zork/nlg/refer); the "func" or "store" @zork schema orders them,
 * and zork/nlg/plan aggregates them ("It never allocates and never panics")
 * and picks pronouns. zx_module_summary does the same for a whole file.
 *
 * zx_describe[b, item] writes the paragraph. zx_concepts[] names the
 * `sig explain` concepts the paragraph leaned on (comma-separated), for a
 * "see also" line. zx_doc[b, text, len, line] reads the comment written
 * directly above a declaration.
 */

use[
    F_EXPORT,
    F_PRIVATE,
    F_PUBLIC,
    from defs
];
use[
    N_ATTR,
    N_BIND,
    N_CONST,
    N_ERRSET,
    N_FUNC,
    N_IDENT,
    N_OPDECL,
    N_STORE,
    N_TYPEDEF,
    N_VARIANT,
    from syntax
];
use[
    buf_byte,
    buf_cstr,
    buf_data,
    buf_len,
    buf_mem,
    buf_new,
    byte_of,
    cstr_addr,
    cstr_at,
    cstr_len,
    mem_eq,
    range_is,
    from rt
];
use[node_a, node_b, node_c, node_con, node_d, node_f, node_flags, node_kind, node_next, node_pos from node];
use[sd_explain from sigma::zork::sigdecl::explain];
use[sd_from_item from sigma::zork::sigdecl::build];
use[sd_print from sigma::zork::sigdecl::print];
use[sd_a, sd_b, sd_c, sd_effects, sd_flags, sd_kind, sd_name, sd_name_len, sd_next from sigma::zork::sigdecl::model];
use[
    SDF_COMPTIME,
    SDF_FOREIGN,
    SDF_ISOLATED,
    SDF_PURE,
    SDF_READONLY,
    SDF_UNSAFE,
    SDQ_INOUT,
    SDQ_NOESCAPE,
    SDQ_OWN,
    SDT_QUAL,
    from sigma::zork::sigdecl::kinds
];
use[zv_say, zv_set_self from sigma::zork::doc::verbal];
use[zn_entity, zn_reset, zn_topic from sigma::zork::nlg::refer];
use[
    zc_adverb,
    zc_clause,
    zc_complement,
    zc_coord,
    zc_coord_add,
    zc_entity,
    zc_front,
    zc_indef,
    zc_modal,
    zc_name,
    zc_object,
    zc_plural,
    zc_poss,
    zc_pp,
    from sigma::zork::nlg::clause
];
use[
    zp_add,
    zp_clause,
    zp_count,
    zp_realise,
    zp_rel,
    zp_schema_apply,
    zp_schema_find,
    zp_tag,
    zp_text,
    from sigma::zork::nlg::plan
];
use[buf_cstr_copy from rt];

const CL_PASSIVE: i64 = 2;
const R_AND: i64      = 11;
const R_ELAB: i64     = 16;
const R_PARA: i64     = 18;

mut G_see: i64   = 0; // the concepts named so far (a buffer)
mut G_store: i64 = 0; // the store of the op being described, or 0
mut G_kept: i64  = 0; // invariant clauses skipped on that op

// describe the ops of store st (0 after): its invariants, which the
// compiler copies onto every op as postconditions, are said once
export func zx_set_store[st: i64] {
    set G_store = st;
}

// is clause c a copy of one of G_store's invariants?
func from_inv[c: i64] return[i64] {
    if[G_store == 0] {
        return 0;
    };
    mut m: i64 = node_c[G_store];
    limit[m != 0] {
        if[(zx_attr_is[m, "inv"] == 1 || zx_attr_is[m, "invariant"] == 1) && node_pos[m] == node_pos[c]] {
            return 1;
        };
        set m = node_next[m];
    };
    return 0;
}

func see[name_text: cstr] {
    if[G_see == 0] {
        set G_see = buf_new[64];
    };
    // once each
    expr n     = buf_len[G_see];
    expr p     = buf_data[G_see];
    mut s: i64 = 0;
    mut i: i64 = 0;
    limit[i <= n][i +%= 1] {
        if[i == n || byte_of[p +% i] == 44] {
            if[range_is[p +% s, i -% s, name_text] == 1] {
                return;
            };
            set s = i +% 1;
        };
    };
    if[n > 0] {
        buf_byte[G_see, 44];
    };
    buf_cstr[G_see, name_text];
}

// the concepts the last paragraphs leaned on, comma-separated (a buffer;
// empty when none), and a fresh list after
export func zx_concepts[] return[i64] {
    if[G_see == 0] {
        set G_see = buf_new[64];
    };
    expr r    = G_see;
    set G_see = buf_new[64];
    return r;
}

// the clause list of a declaration (pre/post/inv/@profile/... N_ATTRs)
export func zx_clauses[n: i64] return[i64] {
    return node_con[n];
}

export func zx_attr_is[c: i64, w_text: cstr] return[i64] {
    return (node_kind[c] == N_ATTR && range_is[node_a[c], node_b[c], w_text] == 1) as i64;
}

// the visibility of a top-level declaration, as a word
export func zx_visibility[n: i64] return[cstr] {
    expr f = node_flags[n];
    if[(f & F_EXPORT) != 0] {
        return "export";
    };
    if[(f & F_PRIVATE) != 0] {
        return "private";
    };
    if[(f & F_PUBLIC) != 0] {
        return "public";
    };
    return "public";
}

// is n one the compiler made (__inv), not written?
export func zx_hidden[n: i64] return[i64] {
    return (node_b[n] >= 2 && byte_of[node_a[n]] == 95 && byte_of[node_a[n] +% 1] == 95) as i64;
}

// the kind word of a declaration ("func", "store", ...), or null for an
// item that is not one
export func zx_kind_word[n: i64] return[cstr] {
    expr k = node_kind[n];
    if[k == N_FUNC] { return "func"; };
    if[k == N_OPDECL] { return "op"; };
    if[k == N_STORE] { return "store"; };
    if[k == N_CONST] { return "const"; };
    if[k == N_TYPEDEF] { return "type"; };
    if[k == N_BIND] { return "expr"; };
    if[k == N_ERRSET] { return "errset"; };
    return null;
}

/*
 * ── parameters ──────────────────────────────────────────────────────────
 */

// does the parameter record p carry qualifier q (at the top of its type,
// under other qualifiers: noescape mut slice[T])?
func param_has[p: i64, q: i64] return[i64] {
    mut t: i64 = sd_a[p];
    limit[t != 0 && sd_kind[t] == SDT_QUAL] {
        if[sd_c[t] == q] {
            return 1;
        };
        set t = sd_a[t];
    };
    return 0;
}

// the parameters qualified q, as "a, b and c" (the count)
export func zx_params_of_mode[b: i64, fnode: i64, q: i64] return[i64] {
    expr r = sd_from_item[fnode];
    if[r == 0] {
        return 0;
    };
    mut cnt: i64 = 0;
    mut it: i64  = sd_b[r];
    limit[it != 0] {
        set cnt +%= param_has[it, q];
        set it = sd_next[it];
    };
    mut k: i64 = 0;
    set it     = sd_b[r];
    limit[it != 0] {
        if[param_has[it, q] == 1] {
            if[k > 0 && k +% 1 == cnt] {
                buf_cstr[b, " and "];
            } elif[k > 0] {
                buf_cstr[b, ", "];
            };
            buf_mem[b, sd_name[it], sd_name_len[it]];
            set k +%= 1;
        };
        set it = sd_next[it];
    };
    return cnt;
}

// the ownership messages: own, noescape and inout parameters
func param_messages[fnode: i64] {
    expr t = buf_new[64];
    if[zx_params_of_mode[t, fnode, SDQ_OWN] > 0] {
        expr c = zx_said["take"];
        zc_object[c, zc_name[cstr_addr["ownership"], 9]];
        zc_pp[c, cstr_addr["of"], 2, zc_name[buf_data[t], buf_len[t]]];
        expr e = zp_rel[R_ELAB];
        zp_add[e, zp_clause[c]];
        zp_add[e, text["the caller's binding is moved and cannot be used after the call"]];
        zx_message["ownership", e];
        see["own"];
    };
    expr t2 = buf_new[64];
    expr nn = zx_params_of_mode[t2, fnode, SDQ_NOESCAPE];
    if[nn > 0] {
        expr c = zx_said["borrow"];
        zc_adverb[c, cstr_addr["only"], cstr_len["only"]];
        zc_object[c, zc_name[buf_data[t2], buf_len[t2]]];
        expr e = zp_rel[R_ELAB];
        zp_add[e, zp_clause[c]];
        if[nn == 1] {
            zp_add[e, text["no pointer into it outlives the call"]];
        } else {
            zp_add[e, text["no pointer into them outlives the call"]];
        };
        zx_message["ownership", e];
        see["noescape"];
    };
    expr t3 = buf_new[64];
    expr ni = zx_params_of_mode[t3, fnode, SDQ_INOUT];
    if[ni > 0] {
        expr c = zx_said["change"];
        zc_modal[c, cstr_addr["may"], cstr_len["may"]];
        zc_object[c, zc_name[buf_data[t3], buf_len[t3]]];
        comp[c, "in place"];
        expr e = zp_rel[R_ELAB];
        zp_add[e, zp_clause[c]];
        if[ni == 1] {
            zp_add[e, text["the caller sees the new value after the call"]];
        } else {
            zp_add[e, text["the caller sees the new values after the call"]];
        };
        zx_message["ownership", e];
        see["exclusivity"];
    };
}

/*
 * ── effects ─────────────────────────────────────────────────────────────
 */

// a clause with the described declaration as its subject, fronted by
// "Being X": the effect level's consequences
func being[front_text: cstr, verb_text: cstr] return[i64] {
    expr c = zx_said[verb_text];
    zc_front[c, cstr_addr[front_text], cstr_len[front_text]];
    return c;
}

func effects_only[does: cstr] return[cstr] {
    if[range_is[cstr_addr[does], cstr_len[does], "none"] == 1] {
        return "no effects, and neither may what it calls";
    };
    expr b = buf_new[64];
    buf_cstr[b, "no effects but "];
    buf_cstr[b, does];
    buf_cstr[b, ", counting what it calls"];
    return cstr_at[buf_cstr_copy[b]];
}

// the effect messages: purity level, unsafe, foreign, comptime
func effect_messages[r: i64] {
    expr f = sd_flags[r];
    if[(f & SDF_PURE) != 0] {
        expr c = being["Being pure", "read"];
        comp[
            c,
            "only its arguments and constants, writes only its own locals and does no I/O, so a call with constant arguments can run at compile time",
        ];
        zx_message["effects", zp_clause[c]];
        see["purity"];
    } elif[(f & SDF_READONLY) != 0] {
        expr c = being["Being read-only", "read"];
        zc_modal[c, cstr_addr["may"], cstr_len["may"]];
        comp[c, "any memory but writes only its own locals"];
        zx_message["effects", zp_clause[c]];
        see["purity"];
    } elif[(f & SDF_ISOLATED) != 0] {
        expr c = being["Being isolated", "touch"];
        comp[c, "only memory reachable from its parameters and captures, and immutable globals"];
        zx_message["effects", zp_clause[c]];
        see["purity"];
    };
    expr does = sd_effects[r];
    if[does != null] {
        expr c = zx_said["have"];
        zc_modal[c, cstr_addr["may"], cstr_len["may"]];
        comp[c, effects_only[does]];
        zx_message["effects", zp_clause[c]];
        see["effect-sets"];
    };
    if[(f & SDF_UNSAFE) != 0] {
        expr c = zx_said["be"];
        comp[c, "unsafe"];
        expr e = zp_rel[R_ELAB];
        zp_add[e, zp_clause[c]];
        zp_add[e, text["a caller takes responsibility for its memory rules, inside an @unsafe block"]];
        zx_message["effects", e];
        see["unsafe"];
    };
    if[(f & SDF_FOREIGN) != 0] {
        expr c = zc_clause[zc_poss[zc_entity[G_ent], cstr_addr["body"], cstr_len["body"]], cstr_addr["be"], 2];
        comp[c, "foreign code, called through the C ABI"];
        zx_message["effects", zp_clause[c]];
        see["ffi"];
    };
    if[(f & SDF_COMPTIME) != 0] {
        expr c = zx_said["run"];
        comp[c, "at compile time"];
        zx_message["effects", zp_clause[c]];
        see["comptime"];
    };
}

/*
 * ── messages ────────────────────────────────────────────────────────────
 *
 * The paragraph is built as tagged messages (zork/nlg/plan) about one entity,
 * the declaration, then ordered by its @zork schema (std/zork/schemas.sig):
 * aggregation, pronouns and connectives are the plan's and realiser's.
 */

mut G_ent: i64  = 0; // the declaration being described (zork/nlg/refer)
mut G_plan: i64 = 0; // its messages, in the order they were found

// a clause whose subject is the declaration
export func zx_said[verb_text: cstr] return[i64] {
    return zc_clause[zc_entity[G_ent], cstr_addr[verb_text], cstr_len[verb_text]];
}

// a complement from a C string: "is *unsafe*"
func comp[c: i64, s_text: cstr] {
    zc_complement[c, cstr_addr[s_text], cstr_len[s_text]];
}

// a text leaf from a C string
func text[s_text: cstr] return[i64] {
    return zp_text[cstr_addr[s_text], cstr_len[s_text]];
}

// add node h to the paragraph as a message of kind tag
export func zx_message[tag_text: cstr, h: i64] {
    zp_add[G_plan, zp_tag[h, cstr_addr[tag_text], cstr_len[tag_text]]];
}

// realise the messages into b, ordered by the schema named
export func zx_finish[b: i64, schema_text: cstr] {
    expr r        = zp_schema_find[cstr_addr[schema_text], cstr_len[schema_text]];
    mut para: i64 = G_plan;
    if[r != 0] {
        set para = zp_schema_apply[r, G_plan];
    };
    zp_realise[b, para];
}

/*
 * ── contracts ───────────────────────────────────────────────────────────
 */

// the conditions of every clause named w, "that A, and that B" (the count)
func conditions[b: i64, n: i64, w_text: cstr] return[i64] {
    mut cnt: i64 = 0;
    mut c: i64   = zx_clauses[n];
    limit[c != 0] {
        if[zx_attr_is[c, w_text] == 1 && node_c[c] != 0] {
            if[from_inv[c] == 1] {
                set G_kept +%= 1;
            } else {
                set cnt +%= 1;
            };
        };
        set c = node_next[c];
    };
    mut k: i64 = 0;
    set c      = zx_clauses[n];
    limit[c != 0] {
        if[zx_attr_is[c, w_text] == 1 && node_c[c] != 0 && from_inv[c] == 0] {
            if[k > 0 && k +% 1 == cnt] {
                buf_cstr[b, ", and "];
            } elif[k > 0] {
                buf_cstr[b, ", "];
            };
            buf_cstr[b, "that "];
            zv_say[b, node_c[c]];
            set k +%= 1;
        };
        set c = node_next[c];
    };
    return cnt;
}

func contract_messages[n: i64] {
    expr pre   = buf_new[128];
    expr post  = buf_new[128];
    set G_kept = 0;
    zv_set_self[(G_store != 0) as i64];
    expr np = conditions[pre, n, "pre"];
    expr nq = conditions[post, n, "post"];
    zv_set_self[0];
    if[G_kept > 0] {
        expr st = zn_entity[node_a[G_store], node_b[G_store], 0, 0, 0, 0];
        expr c  = zx_said["keep"];
        zc_object[c, zc_poss[zc_entity[st], cstr_addr["invariant"], cstr_len["invariant"]]];
        zx_message["contracts", zp_clause[c]];
        see["store-invariants"];
    };
    if[np > 0] {
        expr c = zx_said["require"];
        zc_complement[c, buf_data[pre], buf_len[pre]];
        zx_message["contracts", zp_clause[c]];
        see["pre"];
    };
    if[nq > 0] {
        expr c = zx_said["ensure"];
        zc_complement[c, buf_data[post], buf_len[post]];
        if[np > 0] {
            // the caller's side, then the function's: a bargain
            zc_front[c, cstr_addr["in return"], 9];
        };
        zx_message["contracts", zp_clause[c]];
        see["post"];
    };
}

/*
 * ── resource profiles ───────────────────────────────────────────────────
 */

// one profile entry as a clause about the declaration
func profile_clause[e: i64] return[i64] {
    expr p = node_a[e];
    expr n = node_b[e];
    if[range_is[p, n, "no_alloc"] == 1] {
        return never["allocate"];
    };
    if[range_is[p, n, "no_panic"] == 1] {
        return never["panic"];
    };
    if[range_is[p, n, "no_recursion"] == 1] {
        return never["recurse"];
    };
    if[range_is[p, n, "bounded_stack"] == 1] {
        expr c = zx_said["use"];
        zc_object[c, zc_indef[cstr_addr["stack of bounded size"], cstr_len["stack of bounded size"]]];
        return c;
    };
    if[range_is[p, n, "constant_time"] == 1] {
        expr c = zx_said["run"];
        comp[c, "in time that does not depend on its secret inputs"];
        return c;
    };
    if[range_is[p, n, "public"] == 1] {
        expr names  = zc_coord[cstr_addr["and"], 3];
        mut it: i64 = node_d[e];
        limit[it != 0][it = node_next[it]] {
            zc_coord_add[names, zc_name[node_a[it], node_b[it]]];
        };
        expr c = zx_said["treat"];
        zc_object[c, names];
        comp[c, "as public, not secret"];
        return c;
    };
    expr pb = buf_new[32];
    buf_cstr[pb, "the "];
    buf_mem[pb, p, n];
    buf_cstr[pb, " profile"];
    expr c = zx_said["follow"];
    zc_object[c, zc_name[buf_data[pb], buf_len[pb]]];
    return c;
}

func never[verb_text: cstr] return[i64] {
    expr c = zx_said[verb_text];
    zc_adverb[c, cstr_addr["never"], cstr_len["never"]];
    return c;
}

// the entries of every @profile clause, in order, one message each
func profile_messages[n: i64] {
    mut found: i64 = 0;
    mut c: i64     = zx_clauses[n];
    limit[c != 0][c = node_next[c]] {
        if[zx_attr_is[c, "profile"] == 1] {
            mut e: i64 = node_c[c];
            limit[e != 0][e = node_next[e]] {
                if[node_kind[e] == N_IDENT] {
                    zx_message["profiles", zp_clause[profile_clause[e]]];
                    set found = 1;
                };
            };
        };
    };
    if[found == 1] {
        see["profiles"];
    };
}

/*
 * ── stores ──────────────────────────────────────────────────────────────
 */

// names of the members of kind k, "a, b and c"; the count
export func zx_member_names[b: i64, st: i64, k: i64] return[i64] {
    mut cnt: i64 = 0;
    mut it: i64  = node_c[st];
    limit[it != 0] {
        if[node_kind[it] == k && zx_hidden[it] == 0] {
            set cnt +%= 1;
        };
        set it = node_next[it];
    };
    mut i: i64 = 0;
    set it     = node_c[st];
    limit[it != 0] {
        if[node_kind[it] == k && zx_hidden[it] == 0] {
            if[i > 0 && i +% 1 == cnt] {
                buf_cstr[b, " and "];
            } elif[i > 0] {
                buf_cstr[b, ", "];
            };
            buf_mem[b, node_a[it], node_b[it]];
            set i +%= 1;
        };
        set it = node_next[it];
    };
    return cnt;
}

func store_messages[st: i64] {
    // its invariants
    expr ib      = buf_new[128];
    mut cnt: i64 = 0;
    mut it: i64  = node_c[st];
    zv_set_self[1];
    limit[it != 0] {
        if[(zx_attr_is[it, "inv"] == 1 || zx_attr_is[it, "invariant"] == 1) && node_c[it] != 0] {
            if[cnt > 0] {
                buf_cstr[ib, ", and "];
            } else {
                buf_cstr[ib, "that "];
            };
            zv_say[ib, node_c[it]];
            set cnt +%= 1;
        };
        set it = node_next[it];
    };
    zv_set_self[0];
    expr ob = buf_new[64];
    expr no = zx_member_names[ob, st, N_OPDECL];
    if[cnt > 0] {
        expr c = zx_said["hold"];
        zc_adverb[c, cstr_addr["always"], cstr_len["always"]];
        zc_complement[c, buf_data[ib], buf_len[ib]];
        expr e = zp_rel[R_ELAB];
        zp_add[e, zp_clause[c]];
        // the operations are what check it: one sentence says both
        expr why = buf_new[128];
        if[no == 1] {
            buf_mem[why, buf_data[ob], buf_len[ob]];
            buf_cstr[why, ", its one operation, checks this when it returns"];
        } elif[no > 1] {
            buf_mem[why, buf_data[ob], buf_len[ob]];
            buf_cstr[why, ", its operations, check this when they return"];
        } else {
            buf_cstr[why, "every op checks this when it returns"];
        };
        zp_add[e, zp_text[buf_data[why], buf_len[why]]];
        zx_message["invariant", e];
        see["store-invariants"];
        if[no > 0] {
            see["ops"];
        };
    };
    if[no > 0 && cnt == 0] {
        mut head: i64 = 0;
        if[no == 1] {
            set head = zc_poss[zc_entity[G_ent], cstr_addr["one operation"], cstr_len["one operation"]];
        } else {
            set head = zc_plural[zc_poss[zc_entity[G_ent], cstr_addr["operations"], cstr_len["operations"]]];
        };
        expr c = zc_clause[head, cstr_addr["be"], 2];
        zc_complement[c, buf_data[ob], buf_len[ob]];
        zx_message["ops", zp_clause[c]];
        see["ops"];
    };
    expr vb = buf_new[64];
    expr nv = zx_member_names[vb, st, N_VARIANT];
    if[nv > 0] {
        expr c = zc_clause[
            zc_plural[zc_poss[zc_entity[G_ent], cstr_addr["variants"], cstr_len["variants"]]],
            cstr_addr["be"],
            2,
        ];
        zc_complement[c, buf_data[vb], buf_len[vb]];
        zx_message["variants", zp_clause[c]];
        see["unions"];
    };
}

/*
 * ── the paragraph ───────────────────────────────────────────────────────
 */

// the declaration as Sigma (its signature, no body), into b; 0 when
// sigdecl does not read it
export func zx_signature[b: i64, n: i64] return[i64] {
    expr r = sd_from_item[n];
    if[r == 0] {
        return 0;
    };
    sd_print[b, r];
    return 1;
}

export func zx_describe[b: i64, n: i64] {
    expr k = node_kind[n];
    if[k == N_ERRSET] {
        buf_mem[b, node_a[n], node_b[n]];
        buf_cstr[b, " is an error set"];
        expr vb      = buf_new[64];
        mut cnt: i64 = 0;
        mut it: i64  = node_c[n];
        limit[it != 0] {
            set cnt +%= 1;
            set it = node_next[it];
        };
        set it     = node_c[n];
        mut i: i64 = 0;
        limit[it != 0] {
            if[i > 0 && i +% 1 == cnt] {
                buf_cstr[vb, " and "];
            } elif[i > 0] {
                buf_cstr[vb, ", "];
            };
            buf_mem[vb, node_a[it], node_b[it]];
            set i +%= 1;
            set it = node_next[it];
        };
        if[cnt > 0] {
            buf_cstr[b, ": a function returning T!"];
            buf_mem[b, node_a[n], node_b[n]];
            buf_cstr[b, " fails with "];
            if[cnt == 1] {
                buf_cstr[b, "its one error, "];
            } else {
                buf_cstr[b, "one of "];
            };
            buf_mem[b, buf_data[vb], buf_len[vb]];
        };
        buf_byte[b, 46];
        see["result"];
        return;
    };
    expr r = sd_from_item[n];
    if[r == 0] {
        return;
    };
    // the declaration is the paragraph's entity; sigdecl's sentence says what it is
    zn_reset[];
    zx_begin[sd_name[r], sd_name_len[r]];
    zn_topic[G_ent];
    identity[r];
    if[k == N_FUNC || k == N_OPDECL] {
        param_messages[n];
        effect_messages[r];
        contract_messages[n];
        profile_messages[n];
        if[node_f[n] != 0] {
            see["generics"];
        };
        zx_finish[b, "func"];
    } elif[k == N_STORE] {
        store_messages[n];
        zx_finish[b, "store"];
        see["stores"];
    } else {
        zx_finish[b, "func"];
        if[k == N_CONST] {
            see["comptime"];
        };
    };
}

// sigdecl's sentence ("fill is an exported function that takes ...") as the
// identity message: a clause "NAME is ..." about the entity, so the next
// sentences can say "It"; as text when it does not open with the name
func identity[r: i64] {
    expr t = buf_new[256];
    sd_explain[t, r];
    expr d     = buf_data[t];
    mut m: i64 = buf_len[t];
    if[m > 0 && byte_of[d +% m -% 1] == 46] {
        set m -%= 1;
    };
    expr nn = sd_name_len[r];
    if[m > nn +% 4 && mem_eq[d, nn, cstr_at[sd_name[r]], nn] == 1 && range_is[d +% nn, 4, " is "] == 1] {
        expr c = zx_said["be"];
        zc_complement[c, d +% nn +% 4, m -% nn -% 4];
        zx_message["identity", zp_clause[c]];
        return;
    };
    zx_message["identity", zp_text[d, m]];
}

// start a paragraph about the entity named [p, n): its messages go to a new
// plan; returns the entity
export func zx_begin[p: i64, n: i64] return[i64] {
    set G_ent  = zn_entity[p, n, 0, 0, 0, 0];
    set G_plan = zp_rel[R_PARA];
    return G_ent;
}

// has the paragraph no messages yet?
export func zx_said_nothing[] return[i64] {
    return (zp_count[G_plan] == 0) as i64;
}
