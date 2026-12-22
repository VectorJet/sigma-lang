/*
 * zork/nlg/refer — the discourse model: who has been mentioned, and how to
 * refer to them next (ZORK_PARAGRAPHS.md §3.3, referring expressions).
 *
 * An entity is a thing the text talks about: a function, a parameter, a
 * binding, a person in a story. It has a name ("fill"), optionally a noun
 * ("function"), a gender (it / she / he / they) and a number. Entities are
 * found by name, so the same name is the same entity within one discourse.
 *
 * A discourse is a run of clauses: zn_reset starts one, zn_break marks the
 * start of each clause, zn_mention records each mention. Two rules read it:
 *
 *   zn_focus_ok[e]  the paragraph rule (centering, simplified): e may be a
 *                   pronoun when it was the subject of the clause before, or
 *                   it was the only entity of its gender and number there.
 *                   "fill takes ownership of s. It ..." is fill, not s.
 *   zn_prior_ok[e]  the row rule (ZIL's THIS-IS-IT): e may be "it" when it
 *                   was the last entity mentioned before the current clause.
 *                   This is the rule zg_pronouns has always used for a row.
 *
 *   zn_first[e]     not mentioned yet in this discourse: say it in full
 *                   ("the function fill") where the caller wants that.
 *
 * zn_quiet[1] stops recording, so a caller can realise text to compare it
 * without moving the discourse along.
 */

use[cstr_at, fe_alloc, mem_eq from rt];

const G_THEY: i64 = 3;

// entities live in a fixed table; a discourse rarely names more than a few
const ZN_MAX: i64 = 64;

export store entity_rec {
    mut p:       i64; // the name
    mut n:       i64;
    mut noun_p:  i64; // its noun, or 0: "function", "parameter"
    mut noun_n:  i64;
    mut gender:  i64; // G_* (zork/nlg/clause)
    mut plural:  i64;
    mut last:    i64; // the clause of its last mention (0: none)
    mut subj_at: i64; // the clause it was last the subject of (0: none)
    mut pron_at: i64; // the clause it was last said as a pronoun in (0: none)
}

export func as_entity[h: i64] return[ptr[entity_rec]] {
    @unsafe {
        return bitcast[h, ptr[entity_rec]];
    };
}

mut G_ents: i64   = 0; // ZN_MAX handles
mut G_count: i64  = 0;
mut G_clause: i64 = 0; // the current clause, from 1
mut G_last: i64   = 0; // the entity mentioned last
mut G_prior: i64  = 0; // the entity mentioned last before the current clause
mut G_quiet: i64  = 0;
mut G_topic: i64  = 0; // what the paragraph is about, or 0

func slot[i: i64] return[i64] {
    return G_ents +% i *% 8;
}

func get[i: i64] return[i64] {
    @unsafe {
        return deref[bitcast[slot[i], rawptr], i64];
    };
}

func put[i: i64, v: i64] {
    @unsafe {
        set deref[bitcast[slot[i], rawptr], i64] = v;
    };
}

// start a new discourse: no entity has been mentioned
export func zn_reset[] {
    if[G_ents == 0] {
        set G_ents = fe_alloc[ZN_MAX *% 8];
    };
    set G_count  = 0;
    set G_clause = 1;
    set G_last   = 0;
    set G_prior  = 0;
    set G_quiet  = 0;
    set G_topic  = 0;
}

// e is what the paragraph is about (a declaration, a module): once
// mentioned, it stays in focus, so "It" can come back after sentences about
// other things, as long as nothing with the same pronoun competes
export func zn_topic[e: i64] {
    set G_topic = e;
}

// the entity named by the n bytes at p, made when it is new. The noun,
// gender and number are set on creation only.
export func zn_entity[p: i64, n: i64, noun_p: i64, noun_n: i64, gender: i64, plural: i64] return[i64] {
    if[G_ents == 0] {
        zn_reset[];
    };
    mut i: i64 = 0;
    limit[i < G_count][i +%= 1] {
        expr e = get[i];
        if[as_entity[e].n == n && mem_eq[p, n, cstr_at[as_entity[e].p], n] == 1] {
            // a noun said later still names it ("the function fill")
            if[as_entity[e].noun_n == 0 && noun_n > 0] {
                set as_entity[e].noun_p = noun_p;
                set as_entity[e].noun_n = noun_n;
            };
            return e;
        };
    };
    expr e                  = fe_alloc[sizeof[entity_rec] as i64];
    set as_entity[e].p      = p;
    set as_entity[e].n      = n;
    set as_entity[e].noun_p = noun_p;
    set as_entity[e].noun_n = noun_n;
    set as_entity[e].gender = gender;
    set as_entity[e].plural = plural;
    if[G_count < ZN_MAX] {
        put[G_count, e];
        set G_count +%= 1;
    };
    return e;
}

// a new clause starts
export func zn_break[] {
    if[G_quiet == 1] {
        return;
    };
    set G_prior = G_last;
    set G_clause +%= 1;
}

// the last mention is not one to refer back to (its sentence named others)
export func zn_forget_last[] {
    set G_last = 0;
}

// record a mention of e; subj 1 when it is the clause's subject
export func zn_mention[e: i64, subj: i64] {
    zn_mention_as[e, subj, 0];
}

// the same, pron 1 when the mention was said as a pronoun
export func zn_mention_as[e: i64, subj: i64, pron: i64] {
    if[G_quiet == 1 || e == 0] {
        return;
    };
    set as_entity[e].last = G_clause;
    if[subj == 1] {
        set as_entity[e].subj_at = G_clause;
    };
    if[pron == 1] {
        set as_entity[e].pron_at = G_clause;
    };
    set G_last = e;
}

export func zn_quiet[on: i64] {
    set G_quiet = on;
}

export func zn_first[e: i64] return[i64] {
    return (as_entity[e].last == 0) as i64;
}

// the row rule: e was the last entity mentioned before this clause
export func zn_prior_ok[e: i64] return[i64] {
    return (e != 0 && e == G_prior) as i64;
}

// do a and c take the same pronoun?
func same_pronoun[a: i64, c: i64] return[i64] {
    expr pa = as_entity[a].plural == 1 || as_entity[a].gender == G_THEY;
    expr pc = as_entity[c].plural == 1 || as_entity[c].gender == G_THEY;
    if[pa || pc] {
        return (pa && pc) as i64;
    };
    return (as_entity[a].gender == as_entity[c].gender) as i64;
}

/*
 * the paragraph rule: e may be a pronoun when it is in focus (the subject of
 * the clause before, mentioned there, or already the subject of this clause)
 * and no other entity with the same pronoun competes: one mentioned in this
 * clause, or one mentioned in the clause before, unless e was that clause's
 * subject and the other was not (the subject wins). subj is 1 when e is said
 * as the subject. Said elsewhere, e cannot be this clause's subject (that
 * would be "itself"), so a subject said by its name does not compete: "then
 * fill can write into it". A subject said as a pronoun still does, so the
 * text never reads "it does not borrow it".
 */
export func zn_focus_ok[e: i64, subj: i64] return[i64] {
    if[e == 0 || as_entity[e].last == 0] {
        return 0;
    };
    expr prev  = G_clause -% 1;
    expr esubj = as_entity[e].subj_at == prev;
    if[!esubj && as_entity[e].last != prev && as_entity[e].subj_at != G_clause && e != G_topic] {
        return 0;
    };
    mut i: i64 = 0;
    limit[i < G_count][i +%= 1] {
        expr o = get[i];
        if[o != e && same_pronoun[o, e] == 1] {
            if[as_entity[o].last == G_clause && (subj == 1 || as_entity[o].subj_at != G_clause || as_entity[o].pron_at == G_clause)] {
                return 0;
            };
            if[as_entity[o].last == prev && (!esubj || as_entity[o].subj_at == prev)] {
                return 0;
            };
        };
    };
    return 1;
}
