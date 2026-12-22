/*
 * zork/nlg/clause — clause specs: a sentence as structure, before it is words.
 *
 * This is the bottom layer of the paragraph engine (ZORK_PARAGRAPHS.md §3.4).
 * A reporter, or a planner above it, describes a sentence as parts:
 *
 *   noun phrase   a name, a pronoun, or a coordination of noun phrases
 *   clause        subject, verb, object, complement, prepositional phrases,
 *                 with tense, modal, negation, passive, perfect, progressive
 *   sentence      clauses joined by conjunctions
 *
 * zork/nlg/realise turns these into English: agreement ("sees the new values"),
 * auxiliaries ("cannot be used"), do-support ("does not take"), pronoun case
 * ("them" as an object), articles ("an element") and coordination ("takes n,
 * out and r"). No decision about wording is made on strings.
 *
 * Every record is allocated with fe_alloc and passed as an i64 handle; text is
 * (pointer, length) into memory that outlives the record (a C string, the
 * source, or an arena copy).
 *
 *   expr fill = zc_name["fill", 4];
 *   expr c    = zc_clause[fill, "take", 4];
 *   zc_object[c, zc_name["ownership", 9]];
 *   zc_pp[c, "of", 2, zc_name["s", 1]];
 *   -> fill takes ownership of s
 */

use[fe_alloc, rt_memcpy from rt];

// noun phrase flags
const NP_PLURAL: i64  = 1;   // the head is plural: "bytes"
const NP_INDEF: i64   = 2;   // "a" or "an", picked from the text
const NP_DEF: i64     = 4;   // "the"
const NP_PRONOUN: i64 = 8;   // a pronoun: person, number and gender, no text
const NP_COORD: i64   = 16;  // a coordination: first .. next, joined by conj
const NP_POSS: i64    = 32;  // possessive: "its", "Ring's"
const NP_IDENT: i64   = 64;  // an identifier: never capitalized ("fill takes ...")
const NP_ENTITY: i64  = 128; // an entity (zork/nlg/refer): name or pronoun, by the discourse
const NP_INTRO: i64   = 256; // an entity's first mention says its noun: "the function fill"

// pronoun genders (person 3, singular)
const G_NEUTER: i64 = 0; // it
const G_FEM: i64    = 1; // she
const G_MASC: i64   = 2; // he
const G_THEY: i64   = 3; // singular they: takes plural agreement

// clause flags
const CL_NEG: i64     = 1;  // negated: "does not take"
const CL_PASSIVE: i64 = 2;  // the object becomes the subject: "is taken"
const CL_PERFECT: i64 = 4;  // "has taken"
const CL_PROG: i64    = 8;  // "is taking"
const CL_IMP: i64     = 16; // imperative: no subject, base form

// tenses
const T_PRESENT: i64 = 0;
const T_PAST: i64    = 1;
const T_FUTURE: i64  = 2;

export store np_rec {
    mut flags:  i64;
    mut p:      i64; // the text (not for a pronoun or a coordination)
    mut n:      i64;
    mut person: i64; // 1, 2 or 3
    mut gender: i64; // G_*
    mut first:  i64; // a coordination's first member
    mut next:   i64; // the next member of the coordination this is in
    mut conj_p: i64; // a coordination's conjunction: "and", "or"
    mut conj_n: i64;
    mut tail_p: i64; // text after a possessive head: "its" + "length"
    mut tail_n: i64;
    mut ent:    i64; // NP_ENTITY: the entity
}

export store pp_rec {
    mut prep_p: i64; // "of", "into", "after"
    mut prep_n: i64;
    mut np:     i64;
    mut next:   i64;
}

export store clause_rec {
    mut flags:   i64; // CL_*
    mut tense:   i64; // T_*
    mut subj:    i64; // noun phrase, or 0
    mut verb_p:  i64;
    mut verb_n:  i64;
    mut modal_p: i64; // "can", "must", "may", or 0
    mut modal_n: i64;
    mut adv_p:   i64; // an adverb inside the verb group: "never", "always"
    mut adv_n:   i64;
    mut prt_p:   i64; // a particle: "up" in "fill up"
    mut prt_n:   i64;
    mut iobj:    i64; // indirect object: "gives *the caller* a slice"
    mut obj:     i64; // direct object
    mut comp_p:  i64; // a complement as text: "positive", "in place"
    mut comp_n:  i64;
    mut comp:    i64; // or as a noun phrase: "is *a store*"
    mut pps:     i64; // prepositional phrases, in order
    mut front_p: i64; // a fronted modifier: "After the call"
    mut front_n: i64;
    mut post_p:  i64; // a trailing modifier: "after the call"
    mut post_n:  i64;
}

export store seq_rec {
    mut conj_p: i64; // the conjunction before this clause (0 for the first)
    mut conj_n: i64;
    mut cl:     i64;
    mut next:   i64;
}

export func as_np[h: i64] return[ptr[np_rec]] {
    @unsafe {
        return bitcast[h, ptr[np_rec]];
    };
}

export func as_pp[h: i64] return[ptr[pp_rec]] {
    @unsafe {
        return bitcast[h, ptr[pp_rec]];
    };
}

export func as_clause[h: i64] return[ptr[clause_rec]] {
    @unsafe {
        return bitcast[h, ptr[clause_rec]];
    };
}

export func as_seq[h: i64] return[ptr[seq_rec]] {
    @unsafe {
        return bitcast[h, ptr[seq_rec]];
    };
}

// ── noun phrases ────────────────────────────────────────────────────────

// a name or noun: "fill", "the caller", "bytes"
export func zc_name[p: i64, n: i64] return[i64] {
    expr h              = fe_alloc[sizeof[np_rec] as i64];
    set as_np[h].p      = p;
    set as_np[h].n      = n;
    set as_np[h].person = 3;
    return h;
}

// an identifier from code: zc_ident["fill", 4]; a sentence starting with it
// keeps its case
export func zc_ident[p: i64, n: i64] return[i64] {
    expr h             = zc_name[p, n];
    set as_np[h].flags = NP_IDENT;
    return h;
}

// a mention of an entity (zork/nlg/refer): the realiser says its name, or a
// pronoun when the discourse allows one
export func zc_entity[e: i64] return[i64] {
    expr h              = fe_alloc[sizeof[np_rec] as i64];
    set as_np[h].flags  = NP_ENTITY | NP_IDENT;
    set as_np[h].person = 3;
    set as_np[h].ent    = e;
    return h;
}

// the same, but a first mention says the entity's noun: "the function fill"
export func zc_entity_intro[e: i64] return[i64] {
    expr h             = zc_entity[e];
    set as_np[h].flags = NP_ENTITY | NP_IDENT | NP_INTRO;
    return h;
}

// a noun with "a"/"an" before it: zc_indef["element", 7] -> "an element"
export func zc_indef[p: i64, n: i64] return[i64] {
    expr h             = zc_name[p, n];
    set as_np[h].flags = NP_INDEF;
    return h;
}

// a noun with "the" before it
export func zc_def[p: i64, n: i64] return[i64] {
    expr h             = zc_name[p, n];
    set as_np[h].flags = NP_DEF;
    return h;
}

// a pronoun: person 1-3, plural 0/1, gender G_* (person 3 singular only)
export func zc_pronoun[person: i64, plural: i64, gender: i64] return[i64] {
    expr h              = fe_alloc[sizeof[np_rec] as i64];
    set as_np[h].flags  = NP_PRONOUN;
    set as_np[h].person = person;
    set as_np[h].gender = gender;
    if[plural == 1] {
        set as_np[h].flags = NP_PRONOUN | NP_PLURAL;
    };
    return h;
}

// mark a noun phrase plural ("bytes are"); returns it
export func zc_plural[h: i64] return[i64] {
    set as_np[h].flags = as_np[h].flags | NP_PLURAL;
    return h;
}

// make a noun phrase possessive, owning the text after it:
// zc_poss[it, "length", 6] -> "its length"; zc_poss[Ring, ...] -> "Ring's length"
export func zc_poss[h: i64, p: i64, n: i64] return[i64] {
    set as_np[h].flags  = as_np[h].flags | NP_POSS;
    set as_np[h].tail_p = p;
    set as_np[h].tail_n = n;
    return h;
}

// a coordination: zc_coord["and", 3] then zc_coord_add for each member
export func zc_coord[conj_p: i64, conj_n: i64] return[i64] {
    expr h              = fe_alloc[sizeof[np_rec] as i64];
    set as_np[h].flags  = NP_COORD;
    set as_np[h].person = 3;
    set as_np[h].conj_p = conj_p;
    set as_np[h].conj_n = conj_n;
    return h;
}

export func zc_coord_add[h: i64, member: i64] {
    if[as_np[h].first == 0] {
        set as_np[h].first = member;
        return;
    };
    mut m: i64 = as_np[h].first;
    limit[as_np[m].next != 0][m = as_np[m].next] {};
    set as_np[m].next = member;
}

// ── clauses ─────────────────────────────────────────────────────────────

// subject (a noun phrase or 0) and verb: zc_clause[x, "be", 2]
export func zc_clause[subj: i64, verb_p: i64, verb_n: i64] return[i64] {
    expr h                  = fe_alloc[sizeof[clause_rec] as i64];
    set as_clause[h].subj   = subj;
    set as_clause[h].verb_p = verb_p;
    set as_clause[h].verb_n = verb_n;
    return h;
}

export func zc_object[c: i64, np: i64] {
    set as_clause[c].obj = np;
}

export func zc_iobject[c: i64, np: i64] {
    set as_clause[c].iobj = np;
}

// a complement word or phrase after the verb: "is *positive*", "changes it *in place*"
export func zc_complement[c: i64, p: i64, n: i64] {
    set as_clause[c].comp_p = p;
    set as_clause[c].comp_n = n;
}

// a noun phrase complement: "Ring is *a store*"
export func zc_complement_np[c: i64, np: i64] {
    set as_clause[c].comp = np;
}

// an adverb in the verb group: after the first auxiliary ("has never run",
// "cannot always be"), else before the verb ("never panics")
export func zc_adverb[c: i64, p: i64, n: i64] {
    set as_clause[c].adv_p = p;
    set as_clause[c].adv_n = n;
}

export func zc_particle[c: i64, p: i64, n: i64] {
    set as_clause[c].prt_p = p;
    set as_clause[c].prt_n = n;
}

// append a prepositional phrase: zc_pp[c, "after", 5, zc_def["call", 4]]
export func zc_pp[c: i64, prep_p: i64, prep_n: i64, np: i64] {
    expr h              = fe_alloc[sizeof[pp_rec] as i64];
    set as_pp[h].prep_p = prep_p;
    set as_pp[h].prep_n = prep_n;
    set as_pp[h].np     = np;
    if[as_clause[c].pps == 0] {
        set as_clause[c].pps = h;
        return;
    };
    mut q: i64 = as_clause[c].pps;
    limit[as_pp[q].next != 0][q = as_pp[q].next] {};
    set as_pp[q].next = h;
}

export func zc_front[c: i64, p: i64, n: i64] {
    set as_clause[c].front_p = p;
    set as_clause[c].front_n = n;
}

export func zc_post[c: i64, p: i64, n: i64] {
    set as_clause[c].post_p = p;
    set as_clause[c].post_n = n;
}

export func zc_modal[c: i64, p: i64, n: i64] {
    set as_clause[c].modal_p = p;
    set as_clause[c].modal_n = n;
}

export func zc_tense[c: i64, t: i64] {
    set as_clause[c].tense = t;
}

// a copy of clause c (its parts are shared, not copied)
export func zc_copy[c: i64] return[i64] {
    expr h = fe_alloc[sizeof[clause_rec] as i64];
    rt_memcpy[h, c, sizeof[clause_rec] as i64];
    return h;
}

// set one of the CL_* flags
export func zc_flag[c: i64, f: i64] {
    set as_clause[c].flags = as_clause[c].flags | f;
}

// ── sentences ───────────────────────────────────────────────────────────

// a sentence of one clause; add more with zc_seq_add
export func zc_seq[cl: i64] return[i64] {
    expr h           = fe_alloc[sizeof[seq_rec] as i64];
    set as_seq[h].cl = cl;
    return h;
}

// append a clause after a conjunction ("and", "but", "so", "or", "then")
export func zc_seq_add[s: i64, conj_p: i64, conj_n: i64, cl: i64] {
    expr h               = fe_alloc[sizeof[seq_rec] as i64];
    set as_seq[h].conj_p = conj_p;
    set as_seq[h].conj_n = conj_n;
    set as_seq[h].cl     = cl;
    mut q: i64           = s;
    limit[as_seq[q].next != 0][q = as_seq[q].next] {};
    set as_seq[q].next = h;
}
