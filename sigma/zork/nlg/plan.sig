/*
 * zork/nlg/plan — the paragraph plan: what is said in what order, and how
 * the parts relate (ZORK_PARAGRAPHS.md §3.2, §3.3 aggregation).
 *
 * A plan is a tree. Leaves are clauses: a clause record (zork/nlg/clause), or
 * a clause already written as text (a filled template). Inner nodes are
 * relations, each with its connective:
 *
 *   R_SEQ        steps: "first A, then B, and then C"
 *   R_AND        aggregation: neighbours that share a subject say it once,
 *                "x is a slice, was declared without mut and cannot change";
 *                groups with different subjects are joined ", and"
 *   R_CAUSE      "A, so B"            R_BECAUSE    "A because B"
 *   R_CONTRAST   "A, but B"           R_COND       "if A, B"
 *   R_ELAB       "A: B"               R_CONCESSION "although A, B"
 *   R_PARA       each child its own sentence: capital and full stop
 *
 * Every leaf may carry a tag, the kind of message it is ("params",
 * "contracts"). A schema (@zork schema[NAME, PART, ...]) orders tagged leaves
 * into a paragraph: zp_schema_apply. A PART "x+" gathers every leaf tagged x
 * into one R_AND; "x?" marks it optional (a missing part is never a
 * problem: nothing is said rather than a guess). Leaves no part names follow,
 * in their order.
 *
 * zp_realise[b, h] appends the plan's text without a capital or full stop;
 * zp_text[b, h] appends it as finished prose (R_PARA's sentences, or one).
 */

use[buf_byte, buf_cstr, buf_mem, buf_new, byte_of, cstr_addr, cstr_at, cstr_len, fe_alloc, mem_eq from rt];
use[
    zr_clause,
    zr_mention_subject,
    zr_predicate,
    zr_same_subject,
    zr_sentence_begin,
    zr_sentence_end,
    from sigma::zork::nlg::realise
];
use[zn_break from sigma::zork::nlg::refer];
use[as_clause, zc_coord, zc_coord_add, zc_copy from sigma::zork::nlg::clause];
use[zork_schema_count, zork_schema_find, zork_schema_part from sigma::zork::tables];

// node kinds: leaves, then relations
const PK_CLAUSE: i64    = 1;
const PK_TEXT: i64      = 2;
const PK_SENTS: i64     = 3; // finished sentences, kept as written
const R_SEQ: i64        = 10;
const R_AND: i64        = 11;
const R_CAUSE: i64      = 12;
const R_BECAUSE: i64    = 13;
const R_CONTRAST: i64   = 14;
const R_COND: i64       = 15;
const R_ELAB: i64       = 16;
const R_CONCESSION: i64 = 17;
const R_PARA: i64       = 18;

const CL_PASSIVE: i64 = 2;

const CH_SPACE: i64  = 32;
const CH_SQUOTE: i64 = 39;
const CH_PLUS: i64   = 43;
const CH_QMARK: i64  = 63;

export store plan_rec {
    mut kind:   i64;
    mut cl:     i64; // PK_CLAUSE: the clause record
    mut p:      i64; // PK_TEXT: the text
    mut n:      i64;
    mut subj_n: i64; // PK_TEXT: the length of its subject (a quoted name), or 0
    mut first:  i64; // a relation's first child
    mut next:   i64; // the next sibling
    mut tag_p:  i64; // the message kind, for schemas
    mut tag_n:  i64;
    mut oxford: i64; // R_AND / R_SEQ: ", and" before the last of three or more
    mut sep_p:  i64; // R_AND: what joins groups with different subjects
    mut sep_n:  i64;
}

export func as_plan[h: i64] return[ptr[plan_rec]] {
    @unsafe {
        return bitcast[h, ptr[plan_rec]];
    };
}

func node[kind: i64] return[i64] {
    expr h              = fe_alloc[sizeof[plan_rec] as i64];
    set as_plan[h].kind = kind;
    return h;
}

// ── building ────────────────────────────────────────────────────────────

// a leaf: a clause record
export func zp_clause[cl: i64] return[i64] {
    expr h            = node[PK_CLAUSE];
    set as_plan[h].cl = cl;
    return h;
}

// a leaf: a clause written as text. A quoted name it opens with ('n' is ...)
// is its subject, for aggregation.
export func zp_text[p: i64, n: i64] return[i64] {
    expr h                = node[PK_TEXT];
    set as_plan[h].p      = p;
    set as_plan[h].n      = n;
    set as_plan[h].subj_n = text_subject[p, n];
    return h;
}

// a leaf of finished sentences (capital and full stop included), for a
// paragraph built from text another part of Zork wrote
export func zp_sentences[p: i64, n: i64] return[i64] {
    expr h           = node[PK_SENTS];
    set as_plan[h].p = p;
    set as_plan[h].n = n;
    return h;
}

// a relation (R_*), children added with zp_add
export func zp_rel[kind: i64] return[i64] {
    expr h = node[kind];
    if[kind == R_SEQ] {
        set as_plan[h].oxford = 1;
    };
    return h;
}

export func zp_add[h: i64, child: i64] {
    if[as_plan[h].first == 0] {
        set as_plan[h].first = child;
        return;
    };
    mut q: i64 = as_plan[h].first;
    limit[as_plan[q].next != 0][q = as_plan[q].next] {};
    set as_plan[q].next = child;
}

// tag a node with its message kind (for schemas); returns it
export func zp_tag[h: i64, p: i64, n: i64] return[i64] {
    set as_plan[h].tag_p = p;
    set as_plan[h].tag_n = n;
    return h;
}

// R_AND / R_SEQ style: oxford 1 puts ", and" before the last of three or
// more; sep (or 0) joins R_AND groups with different subjects ("; ")
export func zp_style[h: i64, oxford: i64, sep_p: i64, sep_n: i64] {
    set as_plan[h].oxford = oxford;
    set as_plan[h].sep_p  = sep_p;
    set as_plan[h].sep_n  = sep_n;
}

export func zp_count[h: i64] return[i64] {
    mut k: i64 = 0;
    mut q: i64 = as_plan[h].first;
    limit[q != 0][q = as_plan[q].next] {
        set k +%= 1;
    };
    return k;
}

// the length of the quoted name a text clause opens with ('n' -> 3), when a
// word follows it, or 0
func text_subject[d: i64, n: i64] return[i64] {
    if[n < 3 || byte_of[d] != CH_SQUOTE] {
        return 0;
    };
    mut e: i64 = 1;
    limit[e < n && byte_of[d +% e] != CH_SQUOTE][e +%= 1] {};
    if[e +% 2 >= n || byte_of[d +% e +% 1] != CH_SPACE] {
        return 0;
    };
    return e +% 1;
}

// ── realising ───────────────────────────────────────────────────────────

func is_leaf[h: i64] return[i64] {
    return (as_plan[h].kind == PK_CLAUSE || as_plan[h].kind == PK_TEXT) as i64;
}

// does a complement hold its own coordination (" and ", " or ")?
func coordinated[c: i64] return[i64] {
    expr p     = as_clause[c].comp_p;
    expr n     = as_clause[c].comp_n;
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        if[(i +% 5 <= n && mem_eq[p +% i, 5, cstr_at[cstr_addr[" and "]], 5] == 1) || (i +% 4 <= n && mem_eq[p +% i, 4, cstr_at[cstr_addr[" or "]], 4] == 1)] {
            return 1;
        };
    };
    return 0;
}

func that_clause[c: i64] return[i64] {
    return (as_clause[c].comp_n > 5 && mem_eq[as_clause[c].comp_p, 5, cstr_at[cstr_addr["that "]], 5] == 1) as i64;
}

// would "A and B" (B without its subject) be hard to read? When a complement
// is itself coordinated, or both are that-clauses
func ambiguous_join[a: i64, c: i64] return[i64] {
    if[coordinated[a] == 1 || coordinated[c] == 1] {
        return 1;
    };
    return (that_clause[a] == 1 && that_clause[c] == 1) as i64;
}

// do two leaves share a subject (said once when they are aggregated)?
func same_subject[a: i64, c: i64] return[i64] {
    if[as_plan[a].kind == PK_CLAUSE && as_plan[c].kind == PK_CLAUSE] {
        // clauses whose joining "and" would be ambiguous keep their subjects:
        // "It requires that n is positive and at most 10, and it ensures ..."
        if[ambiguous_join[as_plan[a].cl, as_plan[c].cl] == 1] {
            return 0;
        };
        return zr_same_subject[as_plan[a].cl, as_plan[c].cl];
    };
    if[as_plan[a].kind == PK_TEXT && as_plan[c].kind == PK_TEXT] {
        expr k = as_plan[a].subj_n;
        return (k > 0 && as_plan[c].subj_n == k && mem_eq[as_plan[a].p, k, cstr_at[as_plan[c].p], k] == 1) as i64;
    };
    return 0;
}

// a leaf without its subject
func leaf_predicate[b: i64, h: i64] {
    if[as_plan[h].kind == PK_CLAUSE] {
        zn_break[];
        zr_mention_subject[as_plan[h].cl];
        zr_predicate[b, as_plan[h].cl];
        return;
    };
    expr k = as_plan[h].subj_n;
    buf_mem[b, as_plan[h].p +% k +% 1, as_plan[h].n -% k -% 1];
}

// the same words: both empty, or the same n bytes
func same_words[p: i64, n: i64, q: i64, m: i64] return[i64] {
    return (n == m && (n == 0 || mem_eq[p, n, cstr_at[q], n] == 1)) as i64;
}

// can clauses a and c say their objects together ("takes n and out")? The
// same subject and verb group, an object each, and nothing else after it.
func objects_merge[a: i64, c: i64] return[i64] {
    expr x = as_clause[a];
    expr y = as_clause[c];
    if[x.obj == 0 || y.obj == 0 || (x.flags & CL_PASSIVE) != 0 || x.flags != y.flags || x.tense != y.tense] {
        return 0;
    };
    if[x.iobj != 0 || y.iobj != 0 || x.comp != 0 || y.comp != 0 || x.comp_n > 0 || y.comp_n > 0] {
        return 0;
    };
    if[x.pps != 0 || y.pps != 0 || x.front_n > 0 || y.front_n > 0 || x.post_n > 0 || y.post_n > 0] {
        return 0;
    };
    if[same_words[x.verb_p, x.verb_n, y.verb_p, y.verb_n] == 0 || same_words[x.modal_p, x.modal_n, y.modal_p, y.modal_n] == 0] {
        return 0;
    };
    if[same_words[x.adv_p, x.adv_n, y.adv_p, y.adv_n] == 0 || same_words[x.prt_p, x.prt_n, y.prt_p, y.prt_n] == 0] {
        return 0;
    };
    return zr_same_subject[a, c];
}

// merge neighbouring clause leaves of h whose objects can be said together:
// the first becomes a copy whose object is a coordination
func merge_objects[h: i64] {
    mut q: i64 = as_plan[h].first;
    limit[q != 0] {
        mut coord: i64 = 0;
        limit[as_plan[q].kind == PK_CLAUSE && as_plan[q].next != 0 && as_plan[as_plan[q].next].kind == PK_CLAUSE && objects_merge[as_plan[q].cl, as_plan[as_plan[q].next].cl] == 1] {
            expr r = as_plan[q].next;
            if[coord == 0] {
                set coord = zc_coord[cstr_addr["and"], 3];
                expr cl   = zc_copy[as_plan[q].cl];
                zc_coord_add[coord, as_clause[cl].obj];
                set as_clause[cl].obj = coord;
                set as_plan[q].cl     = cl;
            };
            zc_coord_add[coord, as_clause[as_plan[r].cl].obj];
            set as_plan[q].next = as_plan[r].next;
        };
        set q = as_plan[q].next;
    };
}

// R_AND: runs of neighbours with one subject say it once
func group_leaves[b: i64, h: i64] {
    merge_objects[h];
    mut g: i64  = as_plan[h].first; // the first leaf of the current group
    mut gi: i64 = 0;
    limit[g != 0] {
        // the group [g, e)
        mut e: i64   = as_plan[g].next;
        mut cnt: i64 = 1;
        limit[e != 0 && is_leaf[g] == 1 && is_leaf[e] == 1 && same_subject[g, e] == 1][e = as_plan[e].next] {
            set cnt +%= 1;
        };
        if[gi > 0] {
            if[as_plan[h].sep_n > 0] {
                buf_mem[b, as_plan[h].sep_p, as_plan[h].sep_n];
            } elif[e == 0] {
                buf_cstr[b, ", and "];
            } else {
                buf_cstr[b, ", "];
            };
        };
        zp_realise[b, g];
        mut q: i64 = as_plan[g].next;
        mut m: i64 = 1;
        limit[m < cnt] {
            if[m == cnt -% 1 && cnt > 2 && as_plan[h].oxford == 1] {
                buf_cstr[b, ", and "];
            } elif[m == cnt -% 1] {
                buf_cstr[b, " and "];
            } else {
                buf_cstr[b, ", "];
            };
            leaf_predicate[b, q];
            set q = as_plan[q].next;
            set m +%= 1;
        };
        set g = e;
        set gi +%= 1;
    };
}

// R_SEQ: "first A, then B, and then C"
func steps[b: i64, h: i64] {
    expr k     = zp_count[h];
    mut q: i64 = as_plan[h].first;
    mut j: i64 = 0;
    limit[q != 0] {
        if[k > 1 && j == 0] {
            buf_cstr[b, "first "];
        } elif[j == k -% 1 && k > 2 && as_plan[h].oxford == 1] {
            buf_cstr[b, ", and then "];
        } elif[j > 0] {
            buf_cstr[b, ", then "];
        };
        zp_realise[b, q];
        set q = as_plan[q].next;
        set j +%= 1;
    };
}

// a two-place relation, folded left over more children: before A, between, after
func binary[b: i64, h: i64, pre_text: cstr, mid_text: cstr] {
    mut q: i64 = as_plan[h].first;
    mut j: i64 = 0;
    limit[q != 0] {
        if[j == 0] {
            buf_cstr[b, pre_text];
        } else {
            buf_cstr[b, mid_text];
        };
        zp_realise[b, q];
        set q = as_plan[q].next;
        set j +%= 1;
    };
}

// append the plan h: no capital, no full stop (R_PARA writes sentences)
export func zp_realise[b: i64, h: i64] {
    expr k = as_plan[h].kind;
    if[k == PK_CLAUSE] {
        zn_break[];
        zr_clause[b, as_plan[h].cl];
    } elif[k == PK_TEXT || k == PK_SENTS] {
        buf_mem[b, as_plan[h].p, as_plan[h].n];
    } elif[k == R_SEQ] {
        steps[b, h];
    } elif[k == R_AND] {
        group_leaves[b, h];
    } elif[k == R_CAUSE] {
        binary[b, h, "", ", so "];
    } elif[k == R_BECAUSE] {
        binary[b, h, "", " because "];
    } elif[k == R_CONTRAST] {
        binary[b, h, "", ", but "];
    } elif[k == R_COND] {
        binary[b, h, "if ", ", "];
    } elif[k == R_ELAB] {
        binary[b, h, "", ": "];
    } elif[k == R_CONCESSION] {
        binary[b, h, "although ", ", "];
    } elif[k == R_PARA] {
        mut q: i64 = as_plan[h].first;
        limit[q != 0] {
            zp_sentence[b, q];
            set q = as_plan[q].next;
            if[q != 0] {
                buf_byte[b, CH_SPACE];
            };
        };
    };
}

// the plan h as one sentence: a capital (unless it opens with an identifier)
// and a full stop
export func zp_sentence[b: i64, h: i64] {
    if[as_plan[h].kind == R_PARA || as_plan[h].kind == PK_SENTS] {
        zp_realise[b, h];
        return;
    };
    expr t     = buf_new[128];
    expr outer = zr_sentence_begin[t];
    zp_realise[t, h];
    zr_sentence_end[b, t, outer];
}

// ── schemas ─────────────────────────────────────────────────────────────

// the schema named by the n bytes at p (@zork schema), or 0
export func zp_schema_find[p: i64, n: i64] return[i64] {
    return zork_schema_find[p, n];
}

func word_at[a: i64, i: i64] return[i64] {
    @unsafe {
        return deref[bitcast[a +% i *% 8, rawptr], i64];
    };
}

func word_put[a: i64, i: i64, v: i64] {
    @unsafe {
        set deref[bitcast[a +% i *% 8, rawptr], i64] = v;
    };
}

// does the tag of node q equal the part name (its first n bytes)?
func tag_is[q: i64, part: i64, n: i64] return[i64] {
    return (as_plan[q].tag_n == n && mem_eq[as_plan[q].tag_p, n, cstr_at[part], n] == 1) as i64;
}

/*
 * order the children of the relation h by schema r: a new R_PARA whose
 * sentences follow the schema's parts. A part "x+" gathers every child
 * tagged x into one R_AND (one sentence); "x" or "x?" takes the first child
 * tagged x. Children no part takes follow in their order.
 */
export func zp_schema_apply[r: i64, h: i64] return[i64] {
    expr out   = zp_rel[R_PARA];
    expr k     = zp_count[h];
    expr kids  = fe_alloc[(k +% 1) *% 8]; // the children, before relinking
    expr used  = fe_alloc[(k +% 1) *% 8];
    mut q: i64 = as_plan[h].first;
    mut j: i64 = 0;
    limit[q != 0][q = as_plan[q].next] {
        word_put[kids, j, q];
        set j +%= 1;
    };
    limit[j > 0] {
        set j -%= 1;
        set as_plan[word_at[kids, j]].next = 0;
    };
    expr nparts = zork_schema_count[r];
    mut i: i64  = 0;
    limit[i < nparts][i +%= 1] {
        expr part     = zork_schema_part[r, i];
        mut n: i64    = cstr_len[cstr_at[part]];
        mut many: i64 = 0;
        if[n > 0 && (byte_of[part +% n -% 1] == CH_PLUS || byte_of[part +% n -% 1] == CH_QMARK)] {
            set many = (byte_of[part +% n -% 1] == CH_PLUS) as i64;
            set n -%= 1;
        };
        mut group: i64 = 0;
        mut m: i64     = 0;
        limit[m < k][m +%= 1] {
            expr c = word_at[kids, m];
            if[word_at[used, m] == 0 && tag_is[c, part, n] == 1 && (many == 1 || group == 0)] {
                word_put[used, m, 1];
                if[many == 1 && is_leaf[c] == 0] {
                    // a message with its own structure (an elaboration, a
                    // cause) is a sentence of its own
                    zp_add[out, c];
                } elif[many == 1] {
                    if[group == 0] {
                        set group = zp_rel[R_AND];
                        zp_add[out, group];
                    };
                    zp_add[group, c];
                } else {
                    set group = c;
                    zp_add[out, c];
                };
            };
        };
    };
    // children no part named keep their order at the end
    mut m: i64 = 0;
    limit[m < k][m +%= 1] {
        if[word_at[used, m] == 0] {
            zp_add[out, word_at[kids, m]];
        };
    };
    return out;
}
