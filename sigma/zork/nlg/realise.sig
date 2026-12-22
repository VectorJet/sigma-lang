/*
 * zork/nlg/realise — clause specs (zork/nlg/clause) as English words.
 *
 * The rules follow SimpleNLG's realiser (VerbPhraseHelper, NounPhraseHelper),
 * cut down to what Zork says:
 *
 *   verb group   modal -> have (perfect) -> be (progressive) -> be (passive)
 *                -> main verb. The first word is finite and agrees with the
 *                subject; each auxiliary fixes the form of the next:
 *                "can have been taken", "is being moved".
 *   negation     "not" after the first auxiliary ("is not", "cannot"), or
 *                do-support when there is none ("does not take").
 *   passive      the object becomes the subject, the subject an agent: "by X".
 *   imperative   no subject, base form; negated with "do not".
 *   pronouns     case by role: "it/they" as a subject, "them" as an object,
 *                "its/their" as a possessive.
 *   coordination "n, out and r"; "or" agrees with its last member.
 *   sentences    clauses after the first that share its subject drop it:
 *                "It requires A and ensures B"; three or more take commas.
 *
 * Words come from the lexicon (irregular forms, pirate tone) through
 * zork_word, then the regular rules of zork/morph. be, have and do are
 * built in.
 *
 * zr_np[b, np, case], zr_clause[b, c] and zr_sentence[b, s] append to the
 * byte buffer b. A sentence starts with a capital unless it starts with an
 * identifier ("fill takes ..."), and ends with a full stop.
 */

use[buf_byte, buf_cstr, buf_data, buf_len, buf_mem, buf_new, byte_of, cstr_addr, cstr_at, mem_eq, range_is from rt];
use[zork_article, zork_word from sigma::zork::grammar];
use[zork_inflect from sigma::zork::morph];
use[as_clause, as_np, as_pp, as_seq from sigma::zork::nlg::clause];
use[as_entity, zn_break, zn_first, zn_focus_ok, zn_mention, zn_mention_as, zn_quiet from sigma::zork::nlg::refer];

const ZF_BASE: i64 = 0;
const ZF_PAST: i64 = 2;
const ZF_PART: i64 = 3;
const ZF_ING: i64  = 4;
const ZF_3S: i64   = 5;

// noun phrase flags (zork/nlg/clause)
const NP_PLURAL: i64  = 1;
const NP_INDEF: i64   = 2;
const NP_DEF: i64     = 4;
const NP_PRONOUN: i64 = 8;
const NP_COORD: i64   = 16;
const NP_POSS: i64    = 32;
const NP_IDENT: i64   = 64;
const NP_ENTITY: i64  = 128;
const NP_INTRO: i64   = 256;

const G_FEM: i64  = 1;
const G_MASC: i64 = 2;
const G_THEY: i64 = 3;

const CL_NEG: i64     = 1;
const CL_PASSIVE: i64 = 2;
const CL_PERFECT: i64 = 4;
const CL_PROG: i64    = 8;
const CL_IMP: i64     = 16;

const T_PAST: i64   = 1;
const T_FUTURE: i64 = 2;

// cases
const CASE_SUBJ: i64 = 0;
const CASE_OBJ: i64  = 1;
const CASE_POSS: i64 = 2;

// the form the next word of a verb group takes
const VF_FINITE: i64 = 0;
const VF_BASE: i64   = 1;
const VF_PART: i64   = 2;
const VF_ING: i64    = 3;

const CH_SPACE: i64 = 32;

mut G_subjpos: i64  = 0; // 1 while the subject of a clause is realised
mut G_sent: i64     = 0; // the buffer a sentence is realised into
mut G_lead: i64     = 0; // 1 when that sentence starts with an identifier
const CH_COMMA: i64 = 44;

// ── words ───────────────────────────────────────────────────────────────

func is_word[p: i64, n: i64, w_text: cstr] return[i64] {
    return range_is[p, n, w_text];
}

// a verb in a form (ZF_*): be, have and do are built in, then the lexicon,
// then the regular rules
export func zr_verb[b: i64, p: i64, n: i64, form: i64] {
    if[is_word[p, n, "have"] == 1] {
        if[form == ZF_PAST || form == ZF_PART] {
            buf_cstr[b, "had"];
            return;
        };
        if[form == ZF_3S] {
            buf_cstr[b, "has"];
            return;
        };
    };
    if[is_word[p, n, "do"] == 1] {
        if[form == ZF_PAST] {
            buf_cstr[b, "did"];
            return;
        };
        if[form == ZF_PART] {
            buf_cstr[b, "done"];
            return;
        };
    };
    if[is_word[p, n, "be"] == 1] {
        if[form == ZF_PART] {
            buf_cstr[b, "been"];
            return;
        };
        if[form == ZF_ING] {
            buf_cstr[b, "being"];
            return;
        };
    };
    // a phrasal head "carry out": inflect the first word only
    mut k: i64 = 0;
    limit[k < n && byte_of[p +% k] != CH_SPACE][k +%= 1] {};
    if[zork_word[b, p, k, form] == 0] {
        zork_inflect[b, p, k, form];
    };
    buf_mem[b, p +% k, n -% k];
}

// the finite form of a verb, agreeing with its subject
func finite[b: i64, p: i64, n: i64, tense: i64, plural: i64, person: i64] {
    if[is_word[p, n, "be"] == 1] {
        if[tense == T_PAST] {
            if[plural == 1 || person == 2] {
                buf_cstr[b, "were"];
            } else {
                buf_cstr[b, "was"];
            };
        } elif[plural == 1 || person == 2] {
            buf_cstr[b, "are"];
        } elif[person == 1] {
            buf_cstr[b, "am"];
        } else {
            buf_cstr[b, "is"];
        };
        return;
    };
    if[tense == T_PAST] {
        zr_verb[b, p, n, ZF_PAST];
        return;
    };
    if[plural == 0 && person == 3] {
        zr_verb[b, p, n, ZF_3S];
        return;
    };
    zr_verb[b, p, n, ZF_BASE];
}

// ── noun phrases ────────────────────────────────────────────────────────

// is a noun phrase plural, for agreement?
export func zr_np_plural[h: i64] return[i64] {
    if[h == 0] {
        return 0;
    };
    expr f = as_np[h].flags;
    if[(f & NP_COORD) != 0] {
        if[is_word[as_np[h].conj_p, as_np[h].conj_n, "and"] == 1 && as_np[as_np[h].first].next != 0] {
            return 1;
        };
        // "or", "nor", or one member: agree with the last member
        mut m: i64 = as_np[h].first;
        if[m == 0] {
            return 0;
        };
        limit[as_np[m].next != 0][m = as_np[m].next] {};
        return zr_np_plural[m];
    };
    if[(f & NP_ENTITY) != 0 && (f & NP_POSS) == 0] {
        expr e = as_np[h].ent;
        return (as_entity[e].plural == 1 || as_entity[e].gender == G_THEY) as i64;
    };
    if[(f & NP_POSS) != 0] {
        // "its operations are": the possessed tail decides (zc_plural marks it)
        return ((f & NP_PLURAL) != 0) as i64;
    };
    if[(f & NP_PLURAL) != 0] {
        return 1;
    };
    if[(f & NP_PRONOUN) != 0 && as_np[h].person == 3 && as_np[h].gender == G_THEY] {
        return 1;
    };
    return 0;
}

func np_person[h: i64] return[i64] {
    if[h == 0 || (as_np[h].flags & NP_PRONOUN) == 0] {
        return 3;
    };
    return as_np[h].person;
}

// a pronoun noun phrase in a case
func pronoun[b: i64, h: i64, kase: i64] {
    pronoun_of[b, as_np[h].person, ((as_np[h].flags & NP_PLURAL) != 0) as i64, as_np[h].gender, kase];
}

// the pronoun for a person, number and gender, in a case
func pronoun_of[b: i64, person: i64, plural: i64, g: i64, kase: i64] {
    if[person == 1 && plural == 0] {
        if[kase == CASE_SUBJ] {
            buf_cstr[b, "I"];
        } elif[kase == CASE_OBJ] {
            buf_cstr[b, "me"];
        } else {
            buf_cstr[b, "my"];
        };
    } elif[person == 1] {
        if[kase == CASE_SUBJ] {
            buf_cstr[b, "we"];
        } elif[kase == CASE_OBJ] {
            buf_cstr[b, "us"];
        } else {
            buf_cstr[b, "our"];
        };
    } elif[person == 2] {
        if[kase == CASE_POSS] {
            buf_cstr[b, "your"];
        } else {
            buf_cstr[b, "you"];
        };
    } elif[plural == 1 || g == G_THEY] {
        if[kase == CASE_SUBJ] {
            buf_cstr[b, "they"];
        } elif[kase == CASE_OBJ] {
            buf_cstr[b, "them"];
        } else {
            buf_cstr[b, "their"];
        };
    } elif[g == G_FEM] {
        if[kase == CASE_SUBJ] {
            buf_cstr[b, "she"];
        } else {
            buf_cstr[b, "her"];
        };
    } elif[g == G_MASC] {
        if[kase == CASE_SUBJ] {
            buf_cstr[b, "he"];
        } elif[kase == CASE_OBJ] {
            buf_cstr[b, "him"];
        } else {
            buf_cstr[b, "his"];
        };
    } elif[kase == CASE_POSS] {
        buf_cstr[b, "its"];
    } else {
        buf_cstr[b, "it"];
    };
}

// append noun phrase h in a case (CASE_SUBJ, CASE_OBJ)
export func zr_np[b: i64, h: i64, kase: i64] {
    expr f = as_np[h].flags;
    if[(f & NP_COORD) != 0] {
        mut m: i64 = as_np[h].first;
        mut i: i64 = 0;
        limit[m != 0] {
            if[i > 0] {
                if[as_np[m].next == 0] {
                    buf_byte[b, CH_SPACE];
                    buf_mem[b, as_np[h].conj_p, as_np[h].conj_n];
                    buf_byte[b, CH_SPACE];
                } else {
                    buf_cstr[b, ", "];
                };
            };
            zr_np[b, m, kase];
            set m = as_np[m].next;
            set i +%= 1;
        };
        return;
    };
    if[(f & NP_ENTITY) != 0] {
        entity_np[b, h, kase];
        return;
    };
    if[(f & NP_PRONOUN) != 0] {
        if[(f & NP_POSS) != 0] {
            pronoun[b, h, CASE_POSS];
            buf_byte[b, CH_SPACE];
            buf_mem[b, as_np[h].tail_p, as_np[h].tail_n];
            return;
        };
        pronoun[b, h, kase];
        return;
    };
    expr p = as_np[h].p;
    expr n = as_np[h].n;
    lead[b, f];
    if[(f & NP_INDEF) != 0 && (f & NP_PLURAL) == 0] {
        buf_cstr[b, zork_article[p, n]];
        buf_byte[b, CH_SPACE];
    } elif[(f & NP_DEF) != 0] {
        buf_cstr[b, "the "];
    };
    buf_mem[b, p, n];
    if[(f & NP_POSS) != 0] {
        if[(f & NP_PLURAL) != 0 && n > 0 && byte_of[p +% n -% 1] == 115] {
            buf_cstr[b, "' "];
        } else {
            buf_cstr[b, "'s "];
        };
        buf_mem[b, as_np[h].tail_p, as_np[h].tail_n];
    };
}

// note an identifier written first in the sentence (it keeps its case)
func lead[b: i64, f: i64] {
    if[b == G_sent && buf_len[b] == 0 && (f & NP_IDENT) != 0 && (f & (NP_INDEF | NP_DEF)) == 0] {
        set G_lead = 1;
    };
}

// an entity: a pronoun when the discourse allows one, else its name (with
// its noun on a first mention, for NP_INTRO); then the mention is recorded
func entity_np[b: i64, h: i64, kase: i64] {
    expr f = as_np[h].flags;
    expr e = as_np[h].ent;
    if[zn_focus_ok[e, G_subjpos] == 1] {
        expr plural = as_entity[e].plural;
        if[(f & NP_POSS) != 0] {
            pronoun_of[b, 3, plural, as_entity[e].gender, CASE_POSS];
            buf_byte[b, CH_SPACE];
            buf_mem[b, as_np[h].tail_p, as_np[h].tail_n];
        } else {
            pronoun_of[b, 3, plural, as_entity[e].gender, kase];
        };
        zn_mention_as[e, G_subjpos, 1];
        return;
    };
    if[(f & NP_INTRO) != 0 && zn_first[e] == 1 && as_entity[e].noun_n > 0] {
        buf_cstr[b, "the "];
        buf_mem[b, as_entity[e].noun_p, as_entity[e].noun_n];
        buf_byte[b, CH_SPACE];
    } else {
        lead[b, f];
    };
    buf_mem[b, as_entity[e].p, as_entity[e].n];
    if[(f & NP_POSS) != 0] {
        buf_cstr[b, "'s "];
        buf_mem[b, as_np[h].tail_p, as_np[h].tail_n];
    };
    zn_mention[e, G_subjpos];
}

// ── clauses ─────────────────────────────────────────────────────────────

// the noun phrase said as the subject: the object of a passive clause
func surface_subject[c: i64] return[i64] {
    if[(as_clause[c].flags & CL_PASSIVE) != 0] {
        return as_clause[c].obj;
    };
    return as_clause[c].subj;
}

// one word of a verb group in the form the group is at
func group_word[b: i64, p: i64, n: i64, vf: i64, tense: i64, plural: i64, person: i64] {
    if[vf == VF_FINITE] {
        finite[b, p, n, tense, plural, person];
    } elif[vf == VF_PART] {
        zr_verb[b, p, n, ZF_PART];
    } elif[vf == VF_ING] {
        zr_verb[b, p, n, ZF_ING];
    } else {
        zr_verb[b, p, n, ZF_BASE];
    };
}

// the clause's adverb and a space, when it is still to place; returns 0
func adverb[b: i64, c: i64, pending: i64] return[i64] {
    if[pending == 1] {
        buf_mem[b, as_clause[c].adv_p, as_clause[c].adv_n];
        buf_byte[b, CH_SPACE];
    };
    return 0;
}

// the verb group: modal, auxiliaries, negation, main verb
func verb_group[b: i64, c: i64] {
    expr f       = as_clause[c].flags;
    expr subj    = surface_subject[c];
    expr plural  = zr_np_plural[subj];
    expr person  = np_person[subj];
    expr tense   = as_clause[c].tense;
    mut neg: i64 = ((f & CL_NEG) != 0) as i64;
    mut vf: i64  = VF_FINITE;
    mut mp: i64  = as_clause[c].modal_p;
    mut mn: i64  = as_clause[c].modal_n;
    mut adv: i64 = (as_clause[c].adv_n > 0) as i64; // still to place
    if[mp == 0 && tense == T_FUTURE] {
        set mp = cstr_addr["will"];
        set mn = 4;
    };
    if[(f & CL_IMP) != 0] {
        if[neg == 1] {
            buf_cstr[b, "do not "];
            set neg = 0;
            set adv = adverb[b, c, adv];
        };
        set vf = VF_BASE;
    } elif[mp != 0] {
        if[neg == 1 && is_word[mp, mn, "can"] == 1] {
            buf_cstr[b, "cannot "];
        } else {
            buf_mem[b, mp, mn];
            if[neg == 1] {
                buf_cstr[b, " not"];
            };
            buf_byte[b, CH_SPACE];
        };
        set neg = 0;
        set vf  = VF_BASE;
        set adv = adverb[b, c, adv];
    };
    // the auxiliaries in order, then the main verb
    if[(f & CL_PERFECT) != 0] {
        group_word[b, cstr_addr["have"], 4, vf, tense, plural, person];
        if[neg == 1] {
            buf_cstr[b, " not"];
            set neg = 0;
        };
        buf_byte[b, CH_SPACE];
        set vf  = VF_PART;
        set adv = adverb[b, c, adv];
    };
    if[(f & CL_PROG) != 0] {
        group_word[b, cstr_addr["be"], 2, vf, tense, plural, person];
        if[neg == 1] {
            buf_cstr[b, " not"];
            set neg = 0;
        };
        buf_byte[b, CH_SPACE];
        set vf  = VF_ING;
        set adv = adverb[b, c, adv];
    };
    if[(f & CL_PASSIVE) != 0] {
        group_word[b, cstr_addr["be"], 2, vf, tense, plural, person];
        if[neg == 1] {
            buf_cstr[b, " not"];
            set neg = 0;
        };
        buf_byte[b, CH_SPACE];
        set vf  = VF_PART;
        set adv = adverb[b, c, adv];
    };
    expr vp = as_clause[c].verb_p;
    expr vn = as_clause[c].verb_n;
    if[is_word[vp, vn, "be"] == 1 && vf == VF_FINITE] {
        // the copula takes "not" and the adverb after it: "is not always empty"
        group_word[b, vp, vn, vf, tense, plural, person];
        if[neg == 1] {
            buf_cstr[b, " not"];
        };
        if[adv == 1] {
            buf_byte[b, CH_SPACE];
            buf_mem[b, as_clause[c].adv_p, as_clause[c].adv_n];
        };
        return;
    };
    if[neg == 1] {
        // do-support: "does not take", "did not take"
        group_word[b, cstr_addr["do"], 2, vf, tense, plural, person];
        buf_cstr[b, " not "];
        set adv = adverb[b, c, adv];
        zr_verb[b, vp, vn, ZF_BASE];
        return;
    };
    set adv = adverb[b, c, adv];
    group_word[b, vp, vn, vf, tense, plural, person];
}

// everything after the subject: verb group, objects, complements, phrases
export func zr_predicate[b: i64, c: i64] {
    expr f = as_clause[c].flags;
    verb_group[b, c];
    if[as_clause[c].prt_n > 0] {
        buf_byte[b, CH_SPACE];
        buf_mem[b, as_clause[c].prt_p, as_clause[c].prt_n];
    };
    if[as_clause[c].iobj != 0] {
        buf_byte[b, CH_SPACE];
        zr_np[b, as_clause[c].iobj, CASE_OBJ];
    };
    if[as_clause[c].obj != 0 && (f & CL_PASSIVE) == 0] {
        buf_byte[b, CH_SPACE];
        zr_np[b, as_clause[c].obj, CASE_OBJ];
    };
    if[as_clause[c].comp != 0] {
        buf_byte[b, CH_SPACE];
        zr_np[b, as_clause[c].comp, CASE_SUBJ];
    };
    if[as_clause[c].comp_n > 0] {
        buf_byte[b, CH_SPACE];
        buf_mem[b, as_clause[c].comp_p, as_clause[c].comp_n];
    };
    mut q: i64 = as_clause[c].pps;
    limit[q != 0] {
        buf_byte[b, CH_SPACE];
        buf_mem[b, as_pp[q].prep_p, as_pp[q].prep_n];
        buf_byte[b, CH_SPACE];
        zr_np[b, as_pp[q].np, CASE_OBJ];
        set q = as_pp[q].next;
    };
    if[(f & CL_PASSIVE) != 0 && as_clause[c].subj != 0] {
        buf_cstr[b, " by "];
        zr_np[b, as_clause[c].subj, CASE_OBJ];
    };
    if[as_clause[c].post_n > 0] {
        buf_byte[b, CH_SPACE];
        buf_mem[b, as_clause[c].post_p, as_clause[c].post_n];
    };
}

// a whole clause, without capital or full stop
export func zr_clause[b: i64, c: i64] {
    if[as_clause[c].front_n > 0] {
        buf_mem[b, as_clause[c].front_p, as_clause[c].front_n];
        buf_cstr[b, ", "];
    };
    expr subj = surface_subject[c];
    if[(as_clause[c].flags & CL_IMP) == 0 && subj != 0] {
        set G_subjpos = 1;
        zr_np[b, subj, CASE_SUBJ];
        set G_subjpos = 0;
        buf_byte[b, CH_SPACE];
    };
    zr_predicate[b, c];
}

// ── sentences ───────────────────────────────────────────────────────────

// do two clauses say the same subject? (the same record, or the same words)
export func zr_same_subject[a: i64, c: i64] return[i64] {
    if[(as_clause[a].flags & CL_IMP) != 0 || (as_clause[c].flags & CL_IMP) != 0] {
        return 0;
    };
    if[as_clause[c].front_n > 0] {
        return 0;
    };
    expr x = surface_subject[a];
    expr y = surface_subject[c];
    if[x == 0 || y == 0] {
        return 0;
    };
    if[x == y] {
        return 1;
    };
    if[(as_np[x].flags & NP_ENTITY) != 0 && (as_np[y].flags & NP_ENTITY) != 0] {
        // "its fields" is not the entity itself
        if[((as_np[x].flags | as_np[y].flags) & NP_POSS) != 0] {
            return 0;
        };
        return (as_np[x].ent == as_np[y].ent) as i64;
    };
    // compare the words, without moving the discourse along
    expr bx = buf_new[32];
    expr by = buf_new[32];
    zn_quiet[1];
    zr_np[bx, x, CASE_SUBJ];
    zr_np[by, y, CASE_SUBJ];
    zn_quiet[0];
    if[buf_len[bx] != buf_len[by]] {
        return 0;
    };
    return mem_eq[buf_data[bx], buf_len[bx], cstr_at[buf_data[by]], buf_len[by]];
}

// a clause said without its subject still has it: record the mention
export func zr_mention_subject[cl: i64] {
    expr es = surface_subject[cl];
    if[es != 0 && (as_np[es].flags & NP_ENTITY) != 0] {
        zn_mention_as[as_np[es].ent, 1, 1]; // a dropped subject reads like a pronoun
    };
}

// does item q drop its subject (it shares the subject of the item before it)?
func elides[prev: i64, q: i64] return[i64] {
    if[prev == 0 || q == 0] {
        return 0;
    };
    // only coordination drops a subject: "so", "then", "because" keep it
    expr cp = as_seq[q].conj_p;
    expr cn = as_seq[q].conj_n;
    if[is_word[cp, cn, "and"] == 0 && is_word[cp, cn, "or"] == 0 && is_word[cp, cn, "but"] == 0] {
        return 0;
    };
    return zr_same_subject[as_seq[prev].cl, as_seq[q].cl];
}

// the clauses of sentence s, joined, without capital or full stop
export func zr_clauses[b: i64, s: i64] {
    mut prev: i64 = 0;
    mut q: i64    = s;
    limit[q != 0] {
        expr cl = as_seq[q].cl;
        zn_break[];
        if[prev == 0] {
            zr_clause[b, cl];
        } elif[elides[prev, q] == 1] {
            // a run of shared-subject "and" clauses: "A, B and C"
            expr nx = as_seq[q].next;
            if[is_word[as_seq[q].conj_p, as_seq[q].conj_n, "and"] == 1 && nx != 0 && elides[q, nx] == 1 && is_word[as_seq[nx].conj_p, as_seq[nx].conj_n, "and"] == 1] {
                buf_cstr[b, ", "];
            } else {
                buf_byte[b, CH_SPACE];
                buf_mem[b, as_seq[q].conj_p, as_seq[q].conj_n];
                buf_byte[b, CH_SPACE];
            };
            zr_mention_subject[cl];
            zr_predicate[b, cl];
        } else {
            buf_cstr[b, ", "];
            buf_mem[b, as_seq[q].conj_p, as_seq[q].conj_n];
            buf_byte[b, CH_SPACE];
            zr_clause[b, cl];
        };
        set prev = q;
        set q    = as_seq[q].next;
    };
}

// sentence s: clauses joined, a capital, a full stop
export func zr_sentence[b: i64, s: i64] {
    expr t     = buf_new[128];
    expr outer = zr_sentence_begin[t];
    zr_clauses[t, s];
    zr_sentence_end[b, t, outer];
}

// realise a sentence into the empty buffer t: start noting whether it opens
// with an identifier. Returns the outer sentence buffer, for zr_sentence_end.
export func zr_sentence_begin[t: i64] return[i64] {
    expr outer = G_sent;
    set G_sent = t;
    set G_lead = 0;
    return outer;
}

// the sentence realised into t, appended to b with its capital (unless it
// opens with an identifier) and full stop
export func zr_sentence_end[b: i64, t: i64, outer: i64] {
    set G_sent = outer;
    expr d     = buf_data[t];
    expr n     = buf_len[t];
    if[n == 0] {
        return;
    };
    expr first = byte_of[d];
    if[G_lead == 0 && first >= 97 && first <= 122] {
        buf_byte[b, first -% 32];
    } else {
        buf_byte[b, first];
    };
    buf_mem[b, d +% 1, n -% 1];
    buf_byte[b, 46];
}
