/*
 * std/zork/prose — Zork's paragraph engine as a library: write English
 * paragraphs from structure (book 23.21.6).
 *
 *   use[std::zork::prose];
 *
 *   mut p    = prose::paragraph[];
 *   expr ada = p.entity["Ada", "pilot", prose::SHE];
 *   expr ship = p.entity["the Kestrel", "ship", prose::IT];
 *   expr a   = p.clause[p.mention[ada], "board"];
 *   p.object[a, p.mention[ship]];
 *   p.tense[a, prose::PAST];
 *   expr b   = p.clause[p.mention[ada], "check"];
 *   p.object[b, p.the["fuel"]];
 *   p.tense[b, prose::PAST];
 *   expr c   = p.clause[p.the["gauge"], "read"];
 *   p.complement[c, "empty"];
 *   p.tense[c, prose::PAST];
 *   p.write[p.but[p.join[[p.leaf[a], p.leaf[b]]], p.leaf[c]]];
 *   io::print[p.text[], "\n"];
 *   // Ada boarded the Kestrel and checked the fuel, but the gauge read empty.
 *   p.deinit[];
 *
 * Three layers, as in the compiler's Zork (sigma/zork/nlg):
 *
 *   clauses   noun phrases and clauses as structure: subject, verb, objects,
 *             complements, phrases; tense, modal, negation, passive, perfect,
 *             progressive, imperative. The realiser does agreement, auxiliaries,
 *             do-support, pronoun case, articles and lists (prose/realise).
 *   discourse entities: things the text talks about. A mention of one is its
 *             name or a pronoun, as the paragraph allows (prose/refer).
 *   plans     relations between clauses (join, seq, so, because, but, when,
 *             elab, although, para), aggregation of clauses that share a
 *             subject, and schemas that order tagged messages (prose/plan).
 *
 * Handles are i64 (0 is none). Text given to a paragraph is borrowed: it must
 * outlive the paragraph (string literals and long-lived strings do).
 * Allocation failure panics.
 */

mode[functional];

use[std::core::strings];
use[std::core::errors];
use[std::collections::vector];
use[std::collections::text];
use[std::alloc::allocator];
use[std::alloc::heap];
use[std::zork::prose];

// pronoun genders
const IT: i64   = 0;
const SHE: i64  = 1;
const HE: i64   = 2;
const THEY: i64 = 3; // plural things, or a person who goes by "they"

// tenses
const PRESENT: i64 = 0;
const PAST: i64    = 1;
const FUTURE: i64  = 2;

// noun phrase flags
const NP_PLURAL: i64  = 1;
const NP_INDEF: i64   = 2;
const NP_DEF: i64     = 4;
const NP_PRONOUN: i64 = 8;
const NP_COORD: i64   = 16;
const NP_POSS: i64    = 32;
const NP_IDENT: i64   = 64;
const NP_ENTITY: i64  = 128;
const NP_INTRO: i64   = 256;

// clause flags
const CL_NEG: i64     = 1;
const CL_PASSIVE: i64 = 2;
const CL_PERFECT: i64 = 4;
const CL_PROG: i64    = 8;
const CL_IMP: i64     = 16;

// plan node kinds
const PK_CLAUSE: i64    = 1;
const PK_TEXT: i64      = 2;
const R_SEQ: i64        = 10;
const R_AND: i64        = 11;
const R_CAUSE: i64      = 12;
const R_BECAUSE: i64    = 13;
const R_CONTRAST: i64   = 14;
const R_COND: i64       = 15;
const R_ELAB: i64       = 16;
const R_CONCESSION: i64 = 17;
const R_PARA: i64       = 18;

store Np {
    mut flags:  i64;
    mut text:   str; // a name or noun (not for a pronoun or a list)
    mut person: i64;
    mut gender: i64;
    mut first:  i64; // a list's first member
    mut next:   i64; // the next member of the list this is in
    mut conj:   str; // a list's conjunction
    mut tail:   str; // what a possessive owns: "its *length*"
    mut ent:    i64; // NP_ENTITY: the entity
}

store Pp {
    mut prep: str;
    mut np:   i64;
    mut next: i64;
}

store Clause {
    mut flags:   i64;
    mut tense:   i64;
    mut subj:    i64;
    mut verb:    str;
    mut modal:   str;
    mut adv:     str;
    mut prt:     str;
    mut iobj:    i64;
    mut obj:     i64;
    mut comp:    str;
    mut comp_np: i64;
    mut pps:     i64;
    mut front:   str;
    mut post:    str;
}

store Node {
    mut kind:   i64;
    mut cl:     i64; // PK_CLAUSE
    mut text:   str; // PK_TEXT
    mut subj_n: i64; // PK_TEXT: the length of a leading quoted name
    mut first:  i64;
    mut next:   i64;
    mut tag:    str;
    mut oxford: bool; // ", and" before the last of three or more
    mut sep:    str;  // join: what joins groups with different subjects
}

store Entity {
    mut name:    str;
    mut noun:    str;
    mut gender:  i64;
    mut last:    i64; // the clause of its last mention (0: none)
    mut subj_at: i64; // the clause it was last the subject of
    mut pron_at: i64; // the clause it was last said as a pronoun in
}

store Schema {
    mut name:  str;
    mut parts: str; // space-separated: "identity params+ contracts?"
}

store Paragraph {
    mut nps:     vector::vector[Np];
    mut pps:     vector::vector[Pp];
    mut clauses: vector::vector[Clause];
    mut nodes:   vector::vector[Node];
    mut ents:    vector::vector[Entity];
    mut schemas: vector::vector[Schema];
    mut out:     text::builder;
    // the discourse
    mut clause_no: i64;
    mut last:      i64;
    mut prior:     i64;
    mut topic:     i64;
    mut quiet:     bool;
    mut subjpos:   bool;
    mut sent:      i64;  // where the sentence being written starts in out, or -1
    mut lead:      bool; // that sentence opens with an identifier

    // ── entities ────────────────────────────────────────────────────────

    // the entity named name (made when new): its noun ("" for none) and
    // gender (IT, SHE, HE, THEY)
    op entity[self: inout Paragraph, name: str, noun: str, gender: i64] return[i64] {
        return find_entity[self, name, noun, gender];
    }

    // e is what the paragraph is about: it stays pronounable
    op topic_is[self: inout Paragraph, e: i64] { set self.topic = e; }

    // a mention of entity e: its name, or a pronoun when the paragraph allows
    op mention[self: inout Paragraph, e: i64] return[i64] {
        return add_np[self, NP_ENTITY | NP_IDENT, "", e];
    }

    // the same, but a first mention says its noun: "the function fill"
    op intro[self: inout Paragraph, e: i64] return[i64] {
        return add_np[self, NP_ENTITY | NP_IDENT | NP_INTRO, "", e];
    }

    // ── noun phrases ────────────────────────────────────────────────────

    op name[self: inout Paragraph, s: str] return[i64] { return add_np[self, 0, s, 0]; }
    // an identifier from code: keeps its case at the start of a sentence
    op ident[self: inout Paragraph, s: str] return[i64] { return add_np[self, NP_IDENT, s, 0]; }
    // "a"/"an" picked by sound: p.a["element"] -> "an element"
    op a[self: inout Paragraph, s: str] return[i64] { return add_np[self, NP_INDEF, s, 0]; }
    op the[self: inout Paragraph, s: str] return[i64] { return add_np[self, NP_DEF, s, 0]; }

    // a pronoun: person 1-3, plural, gender (person 3 singular)
    op pronoun[self: inout Paragraph, person: i64, plural: bool, gender: i64] return[i64] {
        mut f = NP_PRONOUN;
        if[plural] {
            set f |= NP_PLURAL;
        };
        expr h       = add_np[self, f, "", 0];
        mut r        = np_at[self, h];
        set r.person = person;
        set r.gender = gender;
        np_put[self, h, r];
        return h;
    }

    // mark a noun phrase plural ("bytes are"); for a possessive, its tail
    op plural[self: inout Paragraph, h: i64] return[i64] {
        mut r = np_at[self, h];
        set r.flags |= NP_PLURAL;
        np_put[self, h, r];
        return h;
    }

    // possessive: p.poss[p.mention[ring], "length"] -> "Ring's length" / "its length"
    op poss[self: inout Paragraph, h: i64, tail: str] return[i64] {
        mut r = np_at[self, h];
        set r.flags |= NP_POSS;
        set r.tail = tail;
        np_put[self, h, r];
        return h;
    }

    // a list joined by conj ("and", "or"): "n, out and r"
    op list[self: inout Paragraph, conj: str, members: slice[i64]] return[i64] {
        expr h     = add_np[self, NP_COORD, "", 0];
        mut r      = np_at[self, h];
        set r.conj = conj;
        np_put[self, h, r];
        over[i = 0 until members.len as i64] {
            list_add[self, h, members[i]];
        };
        return h;
    }

    // one more member for the list h (one started with fewer, or none)
    op include[self: inout Paragraph, h: i64, np: i64] { list_add[self, h, np]; }

    // ── clauses ─────────────────────────────────────────────────────────

    // a clause: subject (a noun phrase, or 0) and verb ("take", "carry out")
    op clause[self: inout Paragraph, subj: i64, verb: str] return[i64] {
        expect[self.clauses.push[Clause[
            flags = 0,
            tense = PRESENT,
            subj = subj,
            verb = verb,
            modal = "",
            adv = "",
            prt = "",
            iobj = 0,
            obj = 0,
            comp = "",
            comp_np = 0,
            pps = 0,
            front = "",
            post = "",
        ]]];
        return self.clauses.count[];
    }

    op object[self: inout Paragraph, c: i64, np: i64] {
        mut r     = cl_at[self, c];
        set r.obj = np;
        cl_put[self, c, r];
    }
    op indirect[self: inout Paragraph, c: i64, np: i64] {
        mut r      = cl_at[self, c];
        set r.iobj = np;
        cl_put[self, c, r];
    }
    // a complement after the verb: "is *positive*", "changes it *in place*"
    op complement[self: inout Paragraph, c: i64, s: str] {
        mut r      = cl_at[self, c];
        set r.comp = s;
        cl_put[self, c, r];
    }
    // a noun phrase complement: "Ring is *a store*"
    op complement_np[self: inout Paragraph, c: i64, np: i64] {
        mut r         = cl_at[self, c];
        set r.comp_np = np;
        cl_put[self, c, r];
    }
    // an adverb in the verb group: "has *never* run", "*never* panics"
    op adverb[self: inout Paragraph, c: i64, s: str] {
        mut r     = cl_at[self, c];
        set r.adv = s;
        cl_put[self, c, r];
    }
    op particle[self: inout Paragraph, c: i64, s: str] {
        mut r     = cl_at[self, c];
        set r.prt = s;
        cl_put[self, c, r];
    }
    op modal[self: inout Paragraph, c: i64, s: str] {
        mut r       = cl_at[self, c];
        set r.modal = s;
        cl_put[self, c, r];
    }
    op front[self: inout Paragraph, c: i64, s: str] {
        mut r       = cl_at[self, c];
        set r.front = s;
        cl_put[self, c, r];
    }
    op post[self: inout Paragraph, c: i64, s: str] {
        mut r      = cl_at[self, c];
        set r.post = s;
        cl_put[self, c, r];
    }
    op tense[self: inout Paragraph, c: i64, t: i64] {
        mut r       = cl_at[self, c];
        set r.tense = t;
        cl_put[self, c, r];
    }
    op negate[self: inout Paragraph, c: i64] { cl_flag[self, c, CL_NEG]; }
    // the object becomes the subject; a subject, if any, becomes "by X"
    op passive[self: inout Paragraph, c: i64] { cl_flag[self, c, CL_PASSIVE]; }
    op perfect[self: inout Paragraph, c: i64] { cl_flag[self, c, CL_PERFECT]; }
    op progressive[self: inout Paragraph, c: i64] { cl_flag[self, c, CL_PROG]; }
    op imperative[self: inout Paragraph, c: i64] { cl_flag[self, c, CL_IMP]; }

    // a prepositional phrase: p.pp[c, "after", p.the["call"]]
    op pp[self: inout Paragraph, c: i64, prep: str, np: i64] {
        expect[self.pps.push[Pp[prep = prep, np = np, next = 0]]];
        expr h = self.pps.count[];
        mut r  = cl_at[self, c];
        if[r.pps == 0] {
            set r.pps = h;
            cl_put[self, c, r];
            return;
        };
        mut q = r.pps;
        limit[self.pps.get[q - 1].next != 0] {
            set q = self.pps.get[q - 1].next;
        };
        mut last      = self.pps.get[q - 1];
        set last.next = h;
        self.pps.put[q - 1, last];
    }

    // ── plans ───────────────────────────────────────────────────────────

    // a leaf: a clause, or text already written ("'n' is a signed integer")
    op leaf[self: inout Paragraph, c: i64] return[i64] { return add_node[self, PK_CLAUSE, c, ""]; }
    op words[self: inout Paragraph, s: str] return[i64] { return add_node[self, PK_TEXT, 0, s]; }

    // aggregation: neighbours sharing a subject say it once, "x is a slice
    // and is sorted, and y is empty"
    op join[self: inout Paragraph, kids: slice[i64]] return[i64] { return add_rel[self, R_AND, kids]; }
    // steps: "first A, then B, and then C"
    op seq[self: inout Paragraph, kids: slice[i64]] return[i64] { return add_rel[self, R_SEQ, kids]; }
    // each its own sentence
    op para[self: inout Paragraph, kids: slice[i64]] return[i64] { return add_rel[self, R_PARA, kids]; }
    // one more part for a join, seq or para node
    op append[self: inout Paragraph, h: i64, part: i64] { add_child[self, h, part]; }
    op so[self: inout Paragraph, a: i64, b: i64] return[i64] { return add_rel[self, R_CAUSE, [a, b]]; }
    op because[self: inout Paragraph, a: i64, b: i64] return[i64] { return add_rel[self, R_BECAUSE, [a, b]]; }
    op but[self: inout Paragraph, a: i64, b: i64] return[i64] { return add_rel[self, R_CONTRAST, [a, b]]; }
    // "if A, B"
    op when[self: inout Paragraph, a: i64, b: i64] return[i64] { return add_rel[self, R_COND, [a, b]]; }
    // "A: B"
    op elab[self: inout Paragraph, a: i64, b: i64] return[i64] { return add_rel[self, R_ELAB, [a, b]]; }
    // "although A, B"
    op although[self: inout Paragraph, a: i64, b: i64] return[i64] { return add_rel[self, R_CONCESSION, [a, b]]; }

    // tag a node with its message kind, for schemas; returns it
    op tag[self: inout Paragraph, h: i64, kind: str] return[i64] {
        mut r     = node_at[self, h];
        set r.tag = kind;
        node_put[self, h, r];
        return h;
    }

    // a schema: its parts, space-separated ("identity params+ contracts?").
    // "x+" gathers every message tagged x into one sentence; "x" or "x?"
    // takes the first. A schema with a known name replaces it.
    op schema[self: inout Paragraph, name: str, parts: str] {
        over[i = 0 until self.schemas.count[]] {
            if[strings::equal[self.schemas.get[i].name, name]] {
                self.schemas.put[i, Schema[name = name, parts = parts]];
                return;
            };
        };
        expect[self.schemas.push[Schema[name = name, parts = parts]]];
    }

    // the children of h ordered by the schema named: a para node (h itself
    // when the schema is unknown)
    op order[self: inout Paragraph, name: str, h: i64] return[i64] {
        return schema_apply[self, name, h];
    }

    // ── text ────────────────────────────────────────────────────────────

    // append the plan h as finished prose: its sentences, a space before
    // each but the first in the paragraph
    op write[self: inout Paragraph, h: i64] {
        if[self.out.count[] > 0] {
            put[self, " "];
        };
        write_sentences[self, h];
    }

    // the text so far (owned by the paragraph)
    op text[self: Paragraph] return[str from self] { return self.out.as_str[]; }

    // the text so far, a copy the caller owns (text::free)
    op to_owned[self: Paragraph] return[own str!heap::AllocError] { return self.out.to_owned[]; }

    // the text wrapped at width columns: lines broken at spaces
    op wrapped[self: Paragraph, width: i64] return[own str!heap::AllocError] {
        return wrap[self.out.as_str[], width];
    }

    // forget the text and the discourse; the structures stay usable
    op clear[self: inout Paragraph] {
        self.out.clear[];
        reset_discourse[self];
    }

    op deinit[self: inout Paragraph] {
        self.nps.deinit[];
        self.pps.deinit[];
        self.clauses.deinit[];
        self.nodes.deinit[];
        self.ents.deinit[];
        self.schemas.deinit[];
        self.out.release[];
    }
}

// a paragraph on the process heap
func paragraph[] return[Paragraph] {
    return paragraph_in[heap::default_allocator[]];
}

// a paragraph whose memory comes from a
func paragraph_in[a: allocator::allocator] return[Paragraph] {
    return Paragraph[
        nps = vector::vector_new[Np][a],
        pps = vector::vector_new[Pp][a],
        clauses = vector::vector_new[Clause][a],
        nodes = vector::vector_new[Node][a],
        ents = vector::vector_new[Entity][a],
        schemas = vector::vector_new[Schema][a],
        out = text::builder_new[a],
        clause_no = 1,
        last = 0,
        prior = 0,
        topic = 0,
        quiet = false,
        subjpos = false,
        sent = -1,
        lead = false,
    ];
}

// ── records by handle (index + 1) ───────────────────────────────────────

// a vector push that must not fail
func expect[r: i64!errors::CoreError] {
    match r {
        Ok[x] => {},
        Err[e] => { panic["std::zork::prose: out of memory"]; },
    };
}

func put[p: inout Paragraph, s: str] {
    match p.out.append[s] {
        Ok[x] => {},
        Err[e] => { panic["std::zork::prose: out of memory"]; },
    };
}

func np_at[p: inout Paragraph, h: i64] return[Np] { return p.nps.get[h - 1]; }
func np_put[p: inout Paragraph, h: i64, r: Np] { p.nps.put[h - 1, r]; }
func cl_at[p: inout Paragraph, h: i64] return[Clause] { return p.clauses.get[h - 1]; }
func cl_put[p: inout Paragraph, h: i64, r: Clause] { p.clauses.put[h - 1, r]; }
func node_at[p: inout Paragraph, h: i64] return[Node] { return p.nodes.get[h - 1]; }
func node_put[p: inout Paragraph, h: i64, r: Node] { p.nodes.put[h - 1, r]; }
func ent_at[p: inout Paragraph, h: i64] return[Entity] { return p.ents.get[h - 1]; }
func ent_put[p: inout Paragraph, h: i64, r: Entity] { p.ents.put[h - 1, r]; }

func cl_flag[p: inout Paragraph, c: i64, f: i64] {
    mut r = cl_at[p, c];
    set r.flags |= f;
    cl_put[p, c, r];
}

func add_np[p: inout Paragraph, flags: i64, s: str, ent: i64] return[i64] {
    expect[p.nps.push[Np[
        flags = flags,
        text = s,
        person = 3,
        gender = IT,
        first = 0,
        next = 0,
        conj = "",
        tail = "",
        ent = ent,
    ]]];
    return p.nps.count[];
}

func list_add[p: inout Paragraph, h: i64, member: i64] {
    mut r = np_at[p, h];
    if[r.first == 0] {
        set r.first = member;
        np_put[p, h, r];
        return;
    };
    mut m = r.first;
    limit[np_at[p, m].next != 0] {
        set m = np_at[p, m].next;
    };
    mut last      = np_at[p, m];
    set last.next = member;
    np_put[p, m, last];
}

func add_node[p: inout Paragraph, kind: i64, cl: i64, s: str] return[i64] {
    expect[p.nodes.push[Node[
        kind = kind,
        cl = cl,
        text = s,
        subj_n = text_subject[s],
        first = 0,
        next = 0,
        tag = "",
        oxford = kind == R_SEQ,
        sep = "",
    ]]];
    return p.nodes.count[];
}

func add_child[p: inout Paragraph, h: i64, child: i64] {
    mut r = node_at[p, h];
    if[r.first == 0] {
        set r.first = child;
        node_put[p, h, r];
        return;
    };
    mut q = r.first;
    limit[node_at[p, q].next != 0] {
        set q = node_at[p, q].next;
    };
    mut last      = node_at[p, q];
    set last.next = child;
    node_put[p, q, last];
}

func add_rel[p: inout Paragraph, kind: i64, kids: slice[i64]] return[i64] {
    expr h = add_node[p, kind, 0, ""];
    over[i = 0 until kids.len as i64] {
        add_child[p, h, kids[i]];
    };
    return h;
}

// the length of the quoted name a text clause opens with ('n' -> 3), when a
// word follows it, or 0
func text_subject[s: str] return[i64] {
    expr n = strings::len[s];
    if[n < 3 || s[0] != 39 as u8] {
        return 0;
    };
    mut e = 1;
    limit[e < n && s[e] != 39 as u8] {
        set e += 1;
    };
    if[e + 2 >= n || s[e + 1] != ' ' as u8] {
        return 0;
    };
    return e + 1;
}

// s wrapped at width: each line as long as fits, broken at a space
func wrap[s: str, width: i64] return[own str!heap::AllocError] {
    mut b     = text::builder_new[heap::default_allocator[]];
    expr n    = strings::len[s];
    mut start = 0;
    limit[start < n] {
        mut end = start + width;
        if[end >= n] {
            b.append[s[start until n] as str]?;
            break;
        };
        mut cut = end;
        limit[cut > start && s[cut] != ' ' as u8] {
            set cut -= 1;
        };
        if[cut == start] {
            set cut = end; // one word longer than the line
        };
        b.append[s[start until cut] as str]?;
        b.append["\n"]?;
        set start = cut;
        limit[start < n && s[start] == ' ' as u8] {
            set start += 1;
        };
    };
    expr out = b.to_owned[]?;
    b.release[];
    return Ok[out];
}
