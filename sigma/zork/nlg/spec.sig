/*
 * zork/nlg/spec — a one-line text form of a sentence spec, for tests and for
 * trying the realiser by hand: `sig explain --realise SPEC`.
 *
 *   SPEC    CLAUSE { ' ;' CONJ ' ' CLAUSE }      ;so  ;but  ;and  ;or
 *   CLAUSE  FIELD { ' | ' FIELD }
 *   FIELD   KEY ':' VALUE  or a flag: neg passive perfect prog imp
 *
 *   keys    subj obj iobj (noun phrases)   verb modal adv prt front post comp
 *           cnp (a noun phrase complement)  pp (PREP then a noun phrase)
 *           tense: past | future
 *
 *   noun phrase  =fill        an identifier (keeps its case at a sentence start)
 *                @it @they @she @he @I @we @you   a pronoun
 *                a element    "a"/"an" picked from the noun: an element
 *                the call     "the"
 *                bytes*       plural (agreement)
 *                X's tail     possessive: @it's length -> its length
 *                A & B & C    coordination with "and"; A / B with "or"
 *                $fill        an entity (zork/nlg/refer): a name or a pronoun,
 *                             as the discourse allows
 *                $fill:function:it   with its noun and gender (it she he they)
 *                $$fill:function     the first mention says the noun:
 *                             "the function fill"
 *
 *   PARAGRAPH   SPEC { ' // ' SPEC }   sentences sharing one discourse
 *             | PLAN                   a paragraph plan (zork/nlg/plan):
 *
 *   PLAN    REL '(' PLAN { ' ;; ' PLAN } ')'  |  ['#' TAG ' '] LEAF
 *   REL     seq and so because but if elab although para, or schema:NAME
 *           (the children ordered by @zork schema NAME, by their tags)
 *   LEAF    a CLAUSE, or t:TEXT (a clause already written as text)
 *
 *   and(subj:$fill | verb:require | obj:A ;; subj:$fill | verb:ensure | obj:B)
 *     -> fill requires A and ensures B.
 *
 *   subj:=fill | verb:take | obj:ownership | pp:of =s
 *     -> fill takes ownership of s.
 *   subj:@it | verb:use | passive | obj:=s | modal:can | neg | pp:after the call
 *     -> It cannot be used after the call.   (obj is the passive's subject)
 *
 * The spec text must outlive the records: they point into it.
 */

use[buf_byte, byte_of, cstr_addr, range_is from rt];
use[zr_sentence from sigma::zork::nlg::realise];
use[zn_entity, zn_reset from sigma::zork::nlg::refer];
use[
    zp_add,
    zp_clause,
    zp_rel,
    zp_schema_apply,
    zp_schema_find,
    zp_sentence,
    zp_tag,
    zp_text,
    from sigma::zork::nlg::plan
];
use[
    as_clause,
    zc_adverb,
    zc_clause,
    zc_complement,
    zc_complement_np,
    zc_coord,
    zc_coord_add,
    zc_def,
    zc_entity,
    zc_entity_intro,
    zc_flag,
    zc_front,
    zc_ident,
    zc_indef,
    zc_iobject,
    zc_modal,
    zc_name,
    zc_object,
    zc_particle,
    zc_plural,
    zc_poss,
    zc_post,
    zc_pp,
    zc_pronoun,
    zc_seq,
    zc_seq_add,
    zc_tense,
    from sigma::zork::nlg::clause
];

const CL_NEG: i64     = 1;
const CL_PASSIVE: i64 = 2;
const CL_PERFECT: i64 = 4;
const CL_PROG: i64    = 8;
const CL_IMP: i64     = 16;

const T_PAST: i64   = 1;
const T_FUTURE: i64 = 2;

const G_NEUTER: i64 = 0;
const G_FEM: i64    = 1;
const G_MASC: i64   = 2;
const G_THEY: i64   = 3;

const CH_HASH: i64   = 35;
const CH_LPAREN: i64 = 40;
const CH_RPAREN: i64 = 41;
const CH_SPACE: i64  = 32;
const CH_DOLLAR: i64 = 36;
const CH_STAR: i64   = 42;
const CH_COLON: i64  = 58;
const CH_EQ: i64     = 61;
const CH_AT: i64     = 64;

// the first place in [p, p+n) where the C string s starts, or -1
func find[p: i64, n: i64, s_text: cstr, m: i64] return[i64] {
    mut i: i64 = 0;
    limit[i +% m <= n] {
        if[range_is[p +% i, m, s_text] == 1] {
            return i;
        };
        set i +%= 1;
    };
    return -1;
}

func starts[p: i64, n: i64, s_text: cstr, m: i64] return[i64] {
    if[n < m] {
        return 0;
    };
    return range_is[p, m, s_text];
}

// a pronoun after '@' (n bytes at p), or 0
func pronoun_of[p: i64, n: i64] return[i64] {
    if[range_is[p, n, "I"] == 1] {
        return zc_pronoun[1, 0, G_NEUTER];
    };
    if[range_is[p, n, "we"] == 1] {
        return zc_pronoun[1, 1, G_NEUTER];
    };
    if[range_is[p, n, "you"] == 1] {
        return zc_pronoun[2, 0, G_NEUTER];
    };
    if[range_is[p, n, "they"] == 1] {
        return zc_pronoun[3, 1, G_NEUTER];
    };
    if[range_is[p, n, "she"] == 1] {
        return zc_pronoun[3, 0, G_FEM];
    };
    if[range_is[p, n, "he"] == 1] {
        return zc_pronoun[3, 0, G_MASC];
    };
    return zc_pronoun[3, 0, G_NEUTER];
}

// an entity mention after '$': [$]NAME[:NOUN[:GENDER]]
func entity_np[p0: i64, n0: i64, plural: i64] return[i64] {
    mut p: i64     = p0;
    mut n: i64     = n0;
    mut intro: i64 = 0;
    if[n > 0 && byte_of[p] == CH_DOLLAR] {
        set intro = 1;
        set p +%= 1;
        set n -%= 1;
    };
    mut k: i64 = 0;
    limit[k < n && byte_of[p +% k] != CH_COLON][k +%= 1] {};
    mut noun_p: i64 = 0;
    mut noun_n: i64 = 0;
    mut g: i64      = G_NEUTER;
    if[k < n] {
        set noun_p = p +% k +% 1;
        mut j: i64 = 0;
        limit[j < n -% k -% 1 && byte_of[noun_p +% j] != CH_COLON][j +%= 1] {};
        set noun_n = j;
        if[j < n -% k -% 1] {
            expr gp = noun_p +% j +% 1;
            expr gn = n -% k -% 2 -% j;
            if[range_is[gp, gn, "she"] == 1] {
                set g = G_FEM;
            } elif[range_is[gp, gn, "he"] == 1] {
                set g = G_MASC;
            } elif[range_is[gp, gn, "they"] == 1] {
                set g = G_THEY;
            };
        };
    };
    expr e = zn_entity[p, k, noun_p, noun_n, g, plural];
    if[intro == 1] {
        return zc_entity_intro[e];
    };
    return zc_entity[e];
}

// one noun phrase without coordination
func simple_np[p: i64, n0: i64] return[i64] {
    mut n: i64 = n0;
    // a possessive: "X's tail"
    expr ap = find[p, n, "'s ", 3];
    if[ap > 0] {
        expr head = simple_np[p, ap];
        return zc_poss[head, p +% ap +% 3, n -% ap -% 3];
    };
    mut plural: i64 = 0;
    if[n > 0 && byte_of[p +% n -% 1] == CH_STAR] {
        set plural = 1;
        set n -%= 1;
    };
    mut h: i64 = 0;
    if[n > 0 && byte_of[p] == CH_DOLLAR] {
        return entity_np[p +% 1, n -% 1, plural];
    };
    if[n > 0 && byte_of[p] == CH_AT] {
        set h = pronoun_of[p +% 1, n -% 1];
    } elif[n > 0 && byte_of[p] == CH_EQ] {
        set h = zc_ident[p +% 1, n -% 1];
    } elif[starts[p, n, "a ", 2] == 1] {
        set h = zc_indef[p +% 2, n -% 2];
    } elif[starts[p, n, "an ", 3] == 1] {
        set h = zc_indef[p +% 3, n -% 3];
    } elif[starts[p, n, "the ", 4] == 1] {
        set h = zc_def[p +% 4, n -% 4];
    } else {
        set h = zc_name[p, n];
    };
    if[plural == 1] {
        return zc_plural[h];
    };
    return h;
}

// a noun phrase, with " & " (and) or " / " (or) coordination
export func zs_np[p: i64, n: i64] return[i64] {
    mut sep_text: cstr  = " & ";
    mut conj_text: cstr = "and";
    mut conj_n: i64     = 3;
    if[find[p, n, " & ", 3] < 0] {
        if[find[p, n, " / ", 3] < 0] {
            return simple_np[p, n];
        };
        set sep_text  = " / ";
        set conj_text = "or";
        set conj_n    = 2;
    };
    expr h     = zc_coord[cstr_addr[conj_text], conj_n];
    mut q: i64 = p;
    mut m: i64 = n;
    limit {
        expr k = find[q, m, sep_text, 3];
        if[k < 0] {
            zc_coord_add[h, simple_np[q, m]];
            return h;
        };
        zc_coord_add[h, simple_np[q, k]];
        set q +%= k +% 3;
        set m -%= k +% 3;
    };
    return h;
}

// apply one FIELD (n bytes at p) to clause c
func field[c: i64, p: i64, n: i64] {
    mut k: i64 = 0;
    limit[k < n && byte_of[p +% k] != CH_COLON][k +%= 1] {};
    if[k == n] {
        if[range_is[p, n, "neg"] == 1] {
            zc_flag[c, CL_NEG];
        } elif[range_is[p, n, "passive"] == 1] {
            zc_flag[c, CL_PASSIVE];
        } elif[range_is[p, n, "perfect"] == 1] {
            zc_flag[c, CL_PERFECT];
        } elif[range_is[p, n, "prog"] == 1] {
            zc_flag[c, CL_PROG];
        } elif[range_is[p, n, "imp"] == 1] {
            zc_flag[c, CL_IMP];
        };
        return;
    };
    expr v  = p +% k +% 1;
    expr vn = n -% k -% 1;
    if[range_is[p, k, "subj"] == 1] {
        set as_clause[c].subj = zs_np[v, vn];
    } elif[range_is[p, k, "verb"] == 1] {
        set as_clause[c].verb_p = v;
        set as_clause[c].verb_n = vn;
    } elif[range_is[p, k, "obj"] == 1] {
        zc_object[c, zs_np[v, vn]];
    } elif[range_is[p, k, "iobj"] == 1] {
        zc_iobject[c, zs_np[v, vn]];
    } elif[range_is[p, k, "comp"] == 1] {
        zc_complement[c, v, vn];
    } elif[range_is[p, k, "cnp"] == 1] {
        zc_complement_np[c, zs_np[v, vn]];
    } elif[range_is[p, k, "modal"] == 1] {
        zc_modal[c, v, vn];
    } elif[range_is[p, k, "adv"] == 1] {
        zc_adverb[c, v, vn];
    } elif[range_is[p, k, "prt"] == 1] {
        zc_particle[c, v, vn];
    } elif[range_is[p, k, "front"] == 1] {
        zc_front[c, v, vn];
    } elif[range_is[p, k, "post"] == 1] {
        zc_post[c, v, vn];
    } elif[range_is[p, k, "tense"] == 1] {
        if[range_is[v, vn, "past"] == 1] {
            zc_tense[c, T_PAST];
        } elif[range_is[v, vn, "future"] == 1] {
            zc_tense[c, T_FUTURE];
        };
    } elif[range_is[p, k, "pp"] == 1] {
        mut s: i64 = 0;
        limit[s < vn && byte_of[v +% s] != CH_SPACE][s +%= 1] {};
        if[s < vn] {
            zc_pp[c, v, s, zs_np[v +% s +% 1, vn -% s -% 1]];
        };
    };
}

// one CLAUSE (n bytes at p)
export func zs_clause[p: i64, n: i64] return[i64] {
    expr c     = zc_clause[0, 0, 0];
    mut q: i64 = p;
    mut m: i64 = n;
    limit {
        expr k = find[q, m, " | ", 3];
        if[k < 0] {
            field[c, q, m];
            return c;
        };
        field[c, q, k];
        set q +%= k +% 3;
        set m -%= k +% 3;
    };
    return c;
}

// a whole SPEC: clauses joined by " ;CONJ "
export func zs_sentence[p: i64, n: i64] return[i64] {
    mut k: i64 = find[p, n, " ;", 2];
    if[k < 0] {
        return zc_seq[zs_clause[p, n]];
    };
    expr s     = zc_seq[zs_clause[p, k]];
    mut q: i64 = p +% k +% 2;
    mut m: i64 = n -% k -% 2;
    limit {
        // the conjunction, up to the next space
        mut w: i64 = 0;
        limit[w < m && byte_of[q +% w] != CH_SPACE][w +%= 1] {};
        expr cp = q;
        expr cn = w;
        set q +%= w +% 1;
        set m -%= w +% 1;
        set k = find[q, m, " ;", 2];
        if[k < 0] {
            zc_seq_add[s, cp, cn, zs_clause[q, m]];
            return s;
        };
        zc_seq_add[s, cp, cn, zs_clause[q, k]];
        set q +%= k +% 2;
        set m -%= k +% 2;
    };
    return s;
}

// the relation named by the n bytes at p (R_* of zork/nlg/plan), or 0
func rel_of[p: i64, n: i64] return[i64] {
    if[range_is[p, n, "seq"] == 1] {
        return 10;
    };
    if[range_is[p, n, "and"] == 1] {
        return 11;
    };
    if[range_is[p, n, "so"] == 1] {
        return 12;
    };
    if[range_is[p, n, "because"] == 1] {
        return 13;
    };
    if[range_is[p, n, "but"] == 1] {
        return 14;
    };
    if[range_is[p, n, "if"] == 1] {
        return 15;
    };
    if[range_is[p, n, "elab"] == 1] {
        return 16;
    };
    if[range_is[p, n, "although"] == 1] {
        return 17;
    };
    if[range_is[p, n, "para"] == 1] {
        return 18;
    };
    if[n > 7 && range_is[p, 7, "schema:"] == 1] {
        return 18;
    };
    return 0;
}

// the length of a relation word before '(' at p, or 0 when p is a leaf
func rel_head[p: i64, n: i64] return[i64] {
    mut k: i64 = 0;
    limit[k < n && byte_of[p +% k] != CH_LPAREN && byte_of[p +% k] != CH_SPACE][k +%= 1] {};
    if[k == 0 || k >= n || byte_of[p +% k] != CH_LPAREN || byte_of[p +% n -% 1] != CH_RPAREN || rel_of[p, k] == 0] {
        return 0;
    };
    return k;
}

// a PLAN (n bytes at p)
export func zs_plan[p: i64, n: i64] return[i64] {
    expr k = rel_head[p, n];
    if[k == 0] {
        // a leaf, maybe tagged
        mut q: i64  = p;
        mut m: i64  = n;
        mut tp: i64 = 0;
        mut tn: i64 = 0;
        if[m > 1 && byte_of[q] == CH_HASH] {
            mut e: i64 = 1;
            limit[e < m && byte_of[q +% e] != CH_SPACE][e +%= 1] {};
            set tp = q +% 1;
            set tn = e -% 1;
            set q +%= e +% 1;
            set m -%= e +% 1;
        };
        mut leaf: i64 = 0;
        if[m > 2 && range_is[q, 2, "t:"] == 1] {
            set leaf = zp_text[q +% 2, m -% 2];
        } else {
            set leaf = zp_clause[zs_clause[q, m]];
        };
        if[tn > 0] {
            zp_tag[leaf, tp, tn];
        };
        return leaf;
    };
    expr h = zp_rel[rel_of[p, k]];
    // the children: split at " ;; " outside parentheses
    expr e         = p +% n -% 1;
    mut q: i64     = p +% k +% 1;
    mut c: i64     = q;
    mut depth: i64 = 0;
    limit[q < e] {
        expr ch = byte_of[q];
        if[ch == CH_LPAREN] {
            set depth +%= 1;
        } elif[ch == CH_RPAREN] {
            set depth -%= 1;
        } elif[depth == 0 && e -% q >= 4 && range_is[q, 4, " ;; "] == 1] {
            zp_add[h, zs_plan[c, q -% c]];
            set q +%= 4;
            set c = q;
            continue;
        };
        set q +%= 1;
    };
    zp_add[h, zs_plan[c, e -% c]];
    if[k > 7 && range_is[p, 7, "schema:"] == 1] {
        expr r = zp_schema_find[p +% 7, k -% 7];
        if[r != 0] {
            return zp_schema_apply[r, h];
        };
    };
    return h;
}

// a PARAGRAPH: sentences split at " // ", one discourse, appended to b with a
// space between sentences
export func zs_paragraph[b: i64, p: i64, n: i64] {
    zn_reset[];
    if[rel_head[p, n] > 0] {
        zp_sentence[b, zs_plan[p, n]];
        return;
    };
    mut q: i64 = p;
    mut m: i64 = n;
    limit {
        expr k = find[q, m, " // ", 4];
        if[k < 0] {
            zr_sentence[b, zs_sentence[q, m]];
            return;
        };
        zr_sentence[b, zs_sentence[q, k]];
        buf_byte[b, CH_SPACE];
        set q +%= k +% 4;
        set m -%= k +% 4;
    };
}
