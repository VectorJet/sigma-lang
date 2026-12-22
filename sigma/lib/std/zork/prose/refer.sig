/*
 * std/zork/prose/refer — the discourse: who has been mentioned, and when a
 * mention may be a pronoun (sigma/zork/nlg/refer.sig, the same rules).
 *
 * The paragraph counts clauses; each mention of an entity records the clause,
 * whether it was the subject, and whether it was said as a pronoun.
 *
 * focus_ok[p, e, subj]: e may be a pronoun when it is in focus (the subject
 * of the clause before, mentioned there, already this clause's subject, or
 * the paragraph's topic) and no other entity with the same pronoun competes:
 * one mentioned in this clause, or in the clause before unless e was its
 * subject and the other was not. An object pronoun cannot be its own
 * clause's subject ("itself"), so a subject said by name does not compete:
 * "then fill can write into it"; one said as a pronoun does, so the text
 * never reads "it does not borrow it".
 */

mode[functional];

use[std::core::strings];
use[std::zork::prose];

func find_entity[p: inout Paragraph, name: str, noun: str, gender: i64] return[i64] {
    over[i = 0 until p.ents.count[]] {
        mut r = p.ents.get[i];
        if[strings::equal[r.name, name]] {
            // a noun said later still names it
            if[strings::len[r.noun] == 0 && strings::len[noun] > 0] {
                set r.noun = noun;
                p.ents.put[i, r];
            };
            return i + 1;
        };
    };
    expect[p.ents.push[Entity[name = name, noun = noun, gender = gender, last = 0, subj_at = 0, pron_at = 0]]];
    return p.ents.count[];
}

func reset_discourse[p: inout Paragraph] {
    set p.clause_no = 1;
    set p.last      = 0;
    set p.prior     = 0;
    set p.topic     = 0;
    set p.quiet     = false;
    over[i = 0 until p.ents.count[]] {
        mut r         = p.ents.get[i];
        set r.last    = 0;
        set r.subj_at = 0;
        set r.pron_at = 0;
        p.ents.put[i, r];
    };
}

// a new clause starts
func clause_break[p: inout Paragraph] {
    if[p.quiet] {
        return;
    };
    set p.prior = p.last;
    set p.clause_no += 1;
}

func mention_of[p: inout Paragraph, e: i64, subj: bool, pron: bool] {
    if[p.quiet || e == 0] {
        return;
    };
    mut r      = ent_at[p, e];
    set r.last = p.clause_no;
    if[subj] {
        set r.subj_at = p.clause_no;
    };
    if[pron] {
        set r.pron_at = p.clause_no;
    };
    ent_put[p, e, r];
    set p.last = e;
}

func plural_entity[r: Entity] return[bool] {
    return r.gender == THEY;
}

func same_pronoun[a: Entity, c: Entity] return[bool] {
    if[plural_entity[a] || plural_entity[c]] {
        return plural_entity[a] && plural_entity[c];
    };
    return a.gender == c.gender;
}

func focus_ok[p: inout Paragraph, e: i64, subj: bool] return[bool] {
    if[e == 0] {
        return false;
    };
    expr me = ent_at[p, e];
    if[me.last == 0] {
        return false;
    };
    expr now   = p.clause_no;
    expr prev  = now - 1;
    expr esubj = me.subj_at == prev;
    if[!esubj && me.last != prev && me.subj_at != now && e != p.topic] {
        return false;
    };
    over[i = 0 until p.ents.count[]] {
        expr o = p.ents.get[i];
        if[i + 1 != e && same_pronoun[o, me]] {
            if[o.last == now && (subj || o.subj_at != now || o.pron_at == now)] {
                return false;
            };
            if[o.last == prev && (!esubj || o.subj_at == prev)] {
                return false;
            };
        };
    };
    return true;
}
