/*
 * std/zork/prose/realise — clauses as English words (sigma/zork/nlg/realise.sig,
 * the same rules, after SimpleNLG's realiser).
 *
 *   verb group   modal -> have (perfect) -> be (progressive) -> be (passive)
 *                -> main verb; the first word agrees with the subject, each
 *                auxiliary fixes the form of the next: "can have been taken"
 *   negation     "not" after the first auxiliary, or do-support: "does not take"
 *   adverb       after the first auxiliary ("has never run"), else before the
 *                verb ("never panics"); after a finite "be" ("is always empty")
 *   passive      the object becomes the subject, a subject the agent "by X"
 *   imperative   no subject, base form, "do not" when negated
 *   pronouns     "they / them / their" by role
 *   lists        "n, out and r"; "or" agrees with its last member
 *
 * Everything appends to the paragraph's text.
 */

mode[functional];

use[std::core::strings];
use[std::collections::text];
use[std::alloc::heap];
use[std::zork::prose];

const CASE_SUBJ: i64 = 0;
const CASE_OBJ: i64  = 1;
const CASE_POSS: i64 = 2;

// the form the next word of a verb group takes
const VF_FINITE: i64 = 0;
const VF_BASE: i64   = 1;
const VF_PART: i64   = 2;
const VF_ING: i64    = 3;

const UPPER: str = "ABCDEFGHIJKLMNOPQRSTUVWXYZ";

func put_word[p: inout Paragraph, w: Word] {
    put[p, w.a];
    put[p, w.b];
    put[p, w.c];
    put[p, w.d];
}

// a verb in a form (F_BASE, F_PAST, F_PART, F_ING, F_S3)
func verb_form[p: inout Paragraph, v: str, form: i64] {
    put_word[p, word_form[v, form]];
}

// the finite form of a verb, agreeing with its subject
func finite[p: inout Paragraph, v: str, tense: i64, plural: bool, person: i64] {
    if[strings::equal[v, "be"]] {
        if[tense == PAST] {
            if[plural || person == 2] {
                put[p, "were"];
            } else {
                put[p, "was"];
            };
        } elif[plural || person == 2] {
            put[p, "are"];
        } elif[person == 1] {
            put[p, "am"];
        } else {
            put[p, "is"];
        };
        return;
    };
    if[tense == PAST] {
        verb_form[p, v, F_PAST];
    } elif[!plural && person == 3] {
        verb_form[p, v, F_S3];
    } else {
        verb_form[p, v, F_BASE];
    };
}

// ── noun phrases ────────────────────────────────────────────────────────

func np_plural[p: inout Paragraph, h: i64] return[bool] {
    if[h == 0] {
        return false;
    };
    expr r = np_at[p, h];
    if[(r.flags & NP_COORD) != 0] {
        if[r.first == 0] {
            return false;
        };
        if[strings::equal[r.conj, "and"] && np_at[p, r.first].next != 0] {
            return true;
        };
        mut m = r.first;
        limit[np_at[p, m].next != 0] {
            set m = np_at[p, m].next;
        };
        return np_plural[p, m];
    };
    if[(r.flags & NP_ENTITY) != 0 && (r.flags & NP_POSS) == 0] {
        return plural_entity[ent_at[p, r.ent]];
    };
    if[(r.flags & NP_PLURAL) != 0] {
        return true;
    };
    return (r.flags & NP_PRONOUN) != 0 && r.person == 3 && r.gender == THEY;
}

func np_person[p: inout Paragraph, h: i64] return[i64] {
    if[h == 0 || (np_at[p, h].flags & NP_PRONOUN) == 0] {
        return 3;
    };
    return np_at[p, h].person;
}

func pronoun_of[p: inout Paragraph, person: i64, plural: bool, g: i64, kase: i64] {
    if[person == 1 && !plural] {
        if[kase == CASE_SUBJ] { put[p, "I"]; } elif[kase == CASE_OBJ] { put[p, "me"]; } else { put[p, "my"]; };
    } elif[person == 1] {
        if[kase == CASE_SUBJ] { put[p, "we"]; } elif[kase == CASE_OBJ] { put[p, "us"]; } else { put[p, "our"]; };
    } elif[person == 2] {
        if[kase == CASE_POSS] { put[p, "your"]; } else { put[p, "you"]; };
    } elif[plural || g == THEY] {
        if[kase == CASE_SUBJ] { put[p, "they"]; } elif[kase == CASE_OBJ] { put[p, "them"]; } else { put[p, "their"]; };
    } elif[g == SHE] {
        if[kase == CASE_SUBJ] { put[p, "she"]; } else { put[p, "her"]; };
    } elif[g == HE] {
        if[kase == CASE_SUBJ] { put[p, "he"]; } elif[kase == CASE_OBJ] { put[p, "him"]; } else { put[p, "his"]; };
    } elif[kase == CASE_POSS] {
        put[p, "its"];
    } else {
        put[p, "it"];
    };
}

// note an identifier written first in the sentence (it keeps its case)
func note_lead[p: inout Paragraph, flags: i64] {
    if[p.sent >= 0 && p.out.count[] == p.sent && (flags & NP_IDENT) != 0 && (flags & (NP_INDEF | NP_DEF)) == 0] {
        set p.lead = true;
    };
}

func entity_np[p: inout Paragraph, h: i64, kase: i64] {
    expr r  = np_at[p, h];
    expr e  = r.ent;
    expr er = ent_at[p, e];
    if[focus_ok[p, e, p.subjpos]] {
        if[(r.flags & NP_POSS) != 0] {
            pronoun_of[p, 3, plural_entity[er], er.gender, CASE_POSS];
            put[p, " "];
            put[p, r.tail];
        } else {
            pronoun_of[p, 3, plural_entity[er], er.gender, kase];
        };
        mention_of[p, e, p.subjpos, true];
        return;
    };
    if[(r.flags & NP_INTRO) != 0 && er.last == 0 && strings::len[er.noun] > 0] {
        put[p, "the "];
        put[p, er.noun];
        put[p, " "];
    } else {
        note_lead[p, r.flags];
    };
    put[p, er.name];
    if[(r.flags & NP_POSS) != 0] {
        put[p, "'s "];
        put[p, r.tail];
    };
    mention_of[p, e, p.subjpos, false];
}

func say_np[p: inout Paragraph, h: i64, kase: i64] {
    expr r = np_at[p, h];
    if[(r.flags & NP_COORD) != 0] {
        mut m = r.first;
        mut i = 0;
        limit[m != 0] {
            if[i > 0] {
                if[np_at[p, m].next == 0] {
                    put[p, " "];
                    put[p, r.conj];
                    put[p, " "];
                } else {
                    put[p, ", "];
                };
            };
            say_np[p, m, kase];
            set m = np_at[p, m].next;
            set i += 1;
        };
        return;
    };
    if[(r.flags & NP_ENTITY) != 0] {
        entity_np[p, h, kase];
        return;
    };
    if[(r.flags & NP_PRONOUN) != 0] {
        if[(r.flags & NP_POSS) != 0] {
            pronoun_of[p, r.person, (r.flags & NP_PLURAL) != 0, r.gender, CASE_POSS];
            put[p, " "];
            put[p, r.tail];
            return;
        };
        pronoun_of[p, r.person, (r.flags & NP_PLURAL) != 0, r.gender, kase];
        return;
    };
    note_lead[p, r.flags];
    if[(r.flags & NP_INDEF) != 0 && (r.flags & NP_PLURAL) == 0] {
        put[p, article[r.text]];
        put[p, " "];
    } elif[(r.flags & NP_DEF) != 0] {
        put[p, "the "];
    };
    put[p, r.text];
    if[(r.flags & NP_POSS) != 0] {
        put[p, "'s "];
        put[p, r.tail];
    };
}

// ── clauses ─────────────────────────────────────────────────────────────

// the noun phrase said as the subject: the object of a passive clause
func surface_subject[p: inout Paragraph, c: i64] return[i64] {
    expr r = cl_at[p, c];
    if[(r.flags & CL_PASSIVE) != 0] {
        return r.obj;
    };
    return r.subj;
}

func group_word[p: inout Paragraph, v: str, vf: i64, tense: i64, plural: bool, person: i64] {
    if[vf == VF_FINITE] {
        finite[p, v, tense, plural, person];
    } elif[vf == VF_PART] {
        verb_form[p, v, F_PART];
    } elif[vf == VF_ING] {
        verb_form[p, v, F_ING];
    } else {
        verb_form[p, v, F_BASE];
    };
}

// the adverb and a space, when still to place; returns false (placed)
func adverb_here[p: inout Paragraph, r: Clause, pending: bool] return[bool] {
    if[pending] {
        put[p, r.adv];
        put[p, " "];
    };
    return false;
}

// an auxiliary: the word, "not" if negation is still to place, a space
func auxiliary[p: inout Paragraph, v: str, vf: i64, tense: i64, plural: bool, person: i64, neg: bool] {
    group_word[p, v, vf, tense, plural, person];
    if[neg] {
        put[p, " not"];
    };
    put[p, " "];
}

func verb_group[p: inout Paragraph, c: i64] {
    expr r      = cl_at[p, c];
    expr subj   = surface_subject[p, c];
    expr plural = np_plural[p, subj];
    expr person = np_person[p, subj];
    mut neg     = (r.flags & CL_NEG) != 0;
    mut adv     = strings::len[r.adv] > 0;
    mut vf      = VF_FINITE;
    mut modal   = r.modal;
    if[strings::len[modal] == 0 && r.tense == FUTURE] {
        set modal = "will";
    };
    if[(r.flags & CL_IMP) != 0] {
        if[neg] {
            put[p, "do not "];
            set neg = false;
            set adv = adverb_here[p, r, adv];
        };
        set vf = VF_BASE;
    } elif[strings::len[modal] > 0] {
        if[neg && strings::equal[modal, "can"]] {
            put[p, "cannot "];
        } else {
            put[p, modal];
            if[neg] {
                put[p, " not"];
            };
            put[p, " "];
        };
        set neg = false;
        set vf  = VF_BASE;
        set adv = adverb_here[p, r, adv];
    };
    if[(r.flags & CL_PERFECT) != 0] {
        auxiliary[p, "have", vf, r.tense, plural, person, neg];
        set neg = false;
        set vf  = VF_PART;
        set adv = adverb_here[p, r, adv];
    };
    if[(r.flags & CL_PROG) != 0] {
        auxiliary[p, "be", vf, r.tense, plural, person, neg];
        set neg = false;
        set vf  = VF_ING;
        set adv = adverb_here[p, r, adv];
    };
    if[(r.flags & CL_PASSIVE) != 0] {
        auxiliary[p, "be", vf, r.tense, plural, person, neg];
        set neg = false;
        set vf  = VF_PART;
        set adv = adverb_here[p, r, adv];
    };
    if[strings::equal[r.verb, "be"] && vf == VF_FINITE] {
        group_word[p, r.verb, vf, r.tense, plural, person];
        if[neg] {
            put[p, " not"];
        };
        if[adv] {
            put[p, " "];
            put[p, r.adv];
        };
        return;
    };
    if[neg] {
        group_word[p, "do", vf, r.tense, plural, person];
        put[p, " not "];
        set adv = adverb_here[p, r, adv];
        verb_form[p, r.verb, F_BASE];
        return;
    };
    set adv = adverb_here[p, r, adv];
    group_word[p, r.verb, vf, r.tense, plural, person];
}

// everything after the subject
func predicate[p: inout Paragraph, c: i64] {
    verb_group[p, c];
    expr r = cl_at[p, c];
    if[strings::len[r.prt] > 0] {
        put[p, " "];
        put[p, r.prt];
    };
    if[r.iobj != 0] {
        put[p, " "];
        say_np[p, r.iobj, CASE_OBJ];
    };
    if[r.obj != 0 && (r.flags & CL_PASSIVE) == 0] {
        put[p, " "];
        say_np[p, r.obj, CASE_OBJ];
    };
    if[r.comp_np != 0] {
        put[p, " "];
        say_np[p, r.comp_np, CASE_SUBJ];
    };
    if[strings::len[r.comp] > 0] {
        put[p, " "];
        put[p, r.comp];
    };
    mut q = r.pps;
    limit[q != 0] {
        expr pp = p.pps.get[q - 1];
        put[p, " "];
        put[p, pp.prep];
        put[p, " "];
        say_np[p, pp.np, CASE_OBJ];
        set q = pp.next;
    };
    if[(r.flags & CL_PASSIVE) != 0 && r.subj != 0] {
        put[p, " by "];
        say_np[p, r.subj, CASE_OBJ];
    };
    if[strings::len[r.post] > 0] {
        put[p, " "];
        put[p, r.post];
    };
}

func say_clause[p: inout Paragraph, c: i64] {
    expr r = cl_at[p, c];
    if[strings::len[r.front] > 0] {
        put[p, r.front];
        put[p, ", "];
    };
    expr subj = surface_subject[p, c];
    if[(r.flags & CL_IMP) == 0 && subj != 0] {
        set p.subjpos = true;
        say_np[p, subj, CASE_SUBJ];
        set p.subjpos = false;
        put[p, " "];
    };
    predicate[p, c];
}

// a clause said without its subject still has it
func mention_subject[p: inout Paragraph, c: i64] {
    expr s = surface_subject[p, c];
    if[s != 0 && (np_at[p, s].flags & NP_ENTITY) != 0] {
        mention_of[p, np_at[p, s].ent, true, true];
    };
}

// the words of noun phrase h, without moving the discourse along
func np_words_equal[p: inout Paragraph, x: i64, y: i64] return[bool] {
    expr mark   = p.out.count[];
    expr saved  = p.sent;
    set p.quiet = true;
    set p.sent  = -1;
    say_np[p, x, CASE_SUBJ];
    expr mid = p.out.count[];
    say_np[p, y, CASE_SUBJ];
    expr end    = p.out.count[];
    set p.quiet = false;
    set p.sent  = saved;
    expr all    = p.out.as_str[];
    expr same   = strings::equal[all[mark until mid] as str, all[mid until end] as str];
    p.out.rewind[mark];
    return same;
}

// do two clauses say the same subject?
func same_subject[p: inout Paragraph, a: i64, c: i64] return[bool] {
    expr ra = cl_at[p, a];
    expr rc = cl_at[p, c];
    if[(ra.flags & CL_IMP) != 0 || (rc.flags & CL_IMP) != 0 || strings::len[rc.front] > 0] {
        return false;
    };
    expr x = surface_subject[p, a];
    expr y = surface_subject[p, c];
    if[x == 0 || y == 0] {
        return false;
    };
    if[x == y] {
        return true;
    };
    expr nx = np_at[p, x];
    expr ny = np_at[p, y];
    if[(nx.flags & NP_ENTITY) != 0 && (ny.flags & NP_ENTITY) != 0] {
        if[((nx.flags | ny.flags) & NP_POSS) != 0] {
            return false;
        };
        return nx.ent == ny.ent;
    };
    return np_words_equal[p, x, y];
}

// ── sentences ───────────────────────────────────────────────────────────

// start a sentence at the end of the text; returns the outer sentence start
func sentence_begin[p: inout Paragraph] return[i64] {
    expr outer = p.sent;
    set p.sent = p.out.count[];
    set p.lead = false;
    return outer;
}

// finish it: a capital unless it opens with an identifier, a full stop
func sentence_end[p: inout Paragraph, outer: i64] {
    expr start = p.sent;
    set p.sent = outer;
    if[p.out.count[] <= start] {
        return;
    };
    expr c = p.out.as_str[][start];
    if[!p.lead && strings::is_lower[c]] {
        // the builder's bytes, rewritten in place
        expr tail = p.out.as_str[][start + 1 until p.out.count[]];
        mut keep  = text::builder_new[heap::default_allocator[]];
        match keep.append[tail as str] { Ok[x] => {}, Err[e] => { panic["std::zork::prose: out of memory"]; }, };
        p.out.rewind[start];
        expr k = (c - 'a' as u8) as i64;
        put[p, UPPER[k until k + 1] as str];
        put[p, keep.as_str[]];
        keep.release[];
    };
    put[p, "."];
}
