/*
 * std/zork/prose/plan — paragraph plans: relations, aggregation, schemas
 * (sigma/zork/nlg/plan.sig, the same rules).
 *
 *   join       neighbours that share a subject say it once; clauses with the
 *              same subject and verb share it too: "takes n, out and r";
 *              groups with different subjects are joined ", and"
 *   seq        "first A, then B, and then C"
 *   so         "A, so B"           because   "A because B"
 *   but        "A, but B"          when      "if A, B"
 *   elab       "A: B"              although  "although A, B"
 *   para       each child its own sentence
 *
 * Two clauses keep their subjects when a joining "and" would be ambiguous: a
 * complement is itself coordinated, or both are that-clauses.
 */

mode[functional];

use[std::core::strings];
use[std::collections::vector];
use[std::alloc::heap];
use[std::zork::prose];

func is_leaf[p: inout Paragraph, h: i64] return[bool] {
    expr k = node_at[p, h].kind;
    return k == PK_CLAUSE || k == PK_TEXT;
}

func coordinated[s: str] return[bool] {
    return strings::contains[s, " and "] || strings::contains[s, " or "];
}

func ambiguous_join[p: inout Paragraph, a: i64, c: i64] return[bool] {
    expr x = cl_at[p, a].comp;
    expr y = cl_at[p, c].comp;
    if[coordinated[x] || coordinated[y]] {
        return true;
    };
    return strings::starts_with[x, "that "] && strings::starts_with[y, "that "];
}

func leaves_share_subject[p: inout Paragraph, a: i64, c: i64] return[bool] {
    expr ra = node_at[p, a];
    expr rc = node_at[p, c];
    if[ra.kind == PK_CLAUSE && rc.kind == PK_CLAUSE] {
        if[ambiguous_join[p, ra.cl, rc.cl]] {
            return false;
        };
        return same_subject[p, ra.cl, rc.cl];
    };
    if[ra.kind == PK_TEXT && rc.kind == PK_TEXT] {
        expr k = ra.subj_n;
        return k > 0 && rc.subj_n == k && strings::equal[ra.text[0 until k] as str, rc.text[0 until k] as str];
    };
    return false;
}

// a leaf without its subject
func leaf_predicate[p: inout Paragraph, h: i64] {
    expr r = node_at[p, h];
    if[r.kind == PK_CLAUSE] {
        clause_break[p];
        mention_subject[p, r.cl];
        predicate[p, r.cl];
        return;
    };
    put[p, r.text[r.subj_n + 1 until strings::len[r.text]] as str];
}

// can clauses a and c say their objects together ("takes n and out")?
func objects_merge[p: inout Paragraph, a: i64, c: i64] return[bool] {
    expr x = cl_at[p, a];
    expr y = cl_at[p, c];
    if[x.obj == 0 || y.obj == 0 || (x.flags & CL_PASSIVE) != 0 || x.flags != y.flags || x.tense != y.tense] {
        return false;
    };
    if[x.iobj != 0 || y.iobj != 0 || x.comp_np != 0 || y.comp_np != 0 || strings::len[x.comp] > 0 || strings::len[y.comp] > 0] {
        return false;
    };
    if[x.pps != 0 || y.pps != 0 || strings::len[x.front] > 0 || strings::len[y.front] > 0 || strings::len[x.post] > 0 || strings::len[y.post] > 0] {
        return false;
    };
    if[!strings::equal[x.verb, y.verb] || !strings::equal[x.modal, y.modal] || !strings::equal[x.adv, y.adv] || !strings::equal[x.prt, y.prt]] {
        return false;
    };
    return same_subject[p, a, c];
}

// merge neighbouring clause leaves whose objects can be said together: the
// first becomes a copy whose object is a list
func merge_objects[p: inout Paragraph, h: i64] {
    mut q = node_at[p, h].first;
    limit[q != 0] {
        mut list = 0;
        limit[node_at[p, q].kind == PK_CLAUSE && node_at[p, q].next != 0 && node_at[p, node_at[p, q].next].kind == PK_CLAUSE && objects_merge[p, node_at[p, q].cl, node_at[p, node_at[p, q].next].cl]] {
            expr nx = node_at[p, q].next;
            if[list == 0] {
                set list    = add_np[p, NP_COORD, "", 0];
                mut lr      = np_at[p, list];
                set lr.conj = "and";
                np_put[p, list, lr];
                mut copy = cl_at[p, node_at[p, q].cl];
                list_add[p, list, copy.obj];
                set copy.obj = list;
                expect[p.clauses.push[copy]];
                mut qr    = node_at[p, q];
                set qr.cl = p.clauses.count[];
                node_put[p, q, qr];
            };
            list_add[p, list, cl_at[p, node_at[p, nx].cl].obj];
            mut qr      = node_at[p, q];
            set qr.next = node_at[p, nx].next;
            node_put[p, q, qr];
        };
        set q = node_at[p, q].next;
    };
}

func group_leaves[p: inout Paragraph, h: i64] {
    merge_objects[p, h];
    expr hr = node_at[p, h];
    mut g   = hr.first;
    mut gi  = 0;
    limit[g != 0] {
        mut e   = node_at[p, g].next;
        mut cnt = 1;
        limit[e != 0 && is_leaf[p, g] && is_leaf[p, e] && leaves_share_subject[p, g, e]] {
            set cnt += 1;
            set e = node_at[p, e].next;
        };
        if[gi > 0] {
            if[strings::len[hr.sep] > 0] {
                put[p, hr.sep];
            } elif[e == 0] {
                put[p, ", and "];
            } else {
                put[p, ", "];
            };
        };
        say_node[p, g];
        mut q = node_at[p, g].next;
        mut m = 1;
        limit[m < cnt] {
            if[m == cnt - 1 && cnt > 2 && hr.oxford] {
                put[p, ", and "];
            } elif[m == cnt - 1] {
                put[p, " and "];
            } else {
                put[p, ", "];
            };
            leaf_predicate[p, q];
            set q = node_at[p, q].next;
            set m += 1;
        };
        set g = e;
        set gi += 1;
    };
}

func count_kids[p: inout Paragraph, h: i64] return[i64] {
    mut k = 0;
    mut q = node_at[p, h].first;
    limit[q != 0] {
        set k += 1;
        set q = node_at[p, q].next;
    };
    return k;
}

func steps[p: inout Paragraph, h: i64] {
    expr k  = count_kids[p, h];
    expr hr = node_at[p, h];
    mut q   = hr.first;
    mut j   = 0;
    limit[q != 0] {
        if[k > 1 && j == 0] {
            put[p, "first "];
        } elif[j == k - 1 && k > 2 && hr.oxford] {
            put[p, ", and then "];
        } elif[j > 0] {
            put[p, ", then "];
        };
        say_node[p, q];
        set q = node_at[p, q].next;
        set j += 1;
    };
}

func binary[p: inout Paragraph, h: i64, pre: str, mid: str] {
    mut q = node_at[p, h].first;
    mut j = 0;
    limit[q != 0] {
        if[j == 0] {
            put[p, pre];
        } else {
            put[p, mid];
        };
        say_node[p, q];
        set q = node_at[p, q].next;
        set j += 1;
    };
}

// the plan h: no capital, no full stop (para writes sentences)
func say_node[p: inout Paragraph, h: i64] {
    expr r = node_at[p, h];
    expr k = r.kind;
    if[k == PK_CLAUSE] {
        clause_break[p];
        say_clause[p, r.cl];
    } elif[k == PK_TEXT] {
        put[p, r.text];
    } elif[k == R_SEQ] {
        steps[p, h];
    } elif[k == R_AND] {
        group_leaves[p, h];
    } elif[k == R_CAUSE] {
        binary[p, h, "", ", so "];
    } elif[k == R_BECAUSE] {
        binary[p, h, "", " because "];
    } elif[k == R_CONTRAST] {
        binary[p, h, "", ", but "];
    } elif[k == R_COND] {
        binary[p, h, "if ", ", "];
    } elif[k == R_ELAB] {
        binary[p, h, "", ": "];
    } elif[k == R_CONCESSION] {
        binary[p, h, "although ", ", "];
    } elif[k == R_PARA] {
        mut q = r.first;
        limit[q != 0] {
            write_sentences[p, q];
            set q = node_at[p, q].next;
            if[q != 0] {
                put[p, " "];
            };
        };
    };
}

// the plan h as sentences: a para's children, or one
func write_sentences[p: inout Paragraph, h: i64] {
    if[node_at[p, h].kind == R_PARA] {
        say_node[p, h];
        return;
    };
    expr outer = sentence_begin[p];
    say_node[p, h];
    sentence_end[p, outer];
}

// ── schemas ─────────────────────────────────────────────────────────────

// the next space-separated part of parts at or after i: [start, end)
func part_end[parts: str, i: i64] return[i64] {
    mut e = i;
    limit[e < strings::len[parts] && parts[e] != ' ' as u8] {
        set e += 1;
    };
    return e;
}

func schema_apply[p: inout Paragraph, name: str, h: i64] return[i64] {
    mut parts = "";
    mut found = false;
    over[i = 0 until p.schemas.count[]] {
        if[strings::equal[p.schemas.get[i].name, name]] {
            set parts = p.schemas.get[i].parts;
            set found = true;
        };
    };
    if[!found] {
        return h;
    };
    // the children, unlinked
    expr k   = count_kids[p, h];
    expr out = add_node[p, R_PARA, 0, ""];
    mut kids = vector::vector_new[i64][heap::default_allocator[]];
    mut used = vector::vector_new[bool][heap::default_allocator[]];
    mut q    = node_at[p, h].first;
    limit[q != 0] {
        expect[kids.push[q]];
        expect[used.push[false]];
        expr nx    = node_at[p, q].next;
        mut r      = node_at[p, q];
        set r.next = 0;
        node_put[p, q, r];
        set q = nx;
    };
    mut i = 0;
    limit[i < strings::len[parts]] {
        expr e   = part_end[parts, i];
        mut part = parts[i until e] as str;
        mut many = false;
        if[strings::ends_with[part, "+"] || strings::ends_with[part, "?"]] {
            set many = strings::ends_with[part, "+"];
            set part = part[0 until strings::len[part] - 1] as str;
        };
        mut group = 0;
        over[m = 0 until k] {
            expr c = kids.get[m];
            if[!used.get[m] && strings::equal[node_at[p, c].tag, part] && (many || group == 0)] {
                used.put[m, true];
                if[many && !is_leaf[p, c]] {
                    add_child[p, out, c]; // its own structure: its own sentence
                } elif[many] {
                    if[group == 0] {
                        set group = add_node[p, R_AND, 0, ""];
                        add_child[p, out, group];
                    };
                    add_child[p, group, c];
                } else {
                    set group = c;
                    add_child[p, out, c];
                };
            };
        };
        set i = e + 1;
    };
    over[m = 0 until k] {
        if[!used.get[m]] {
            add_child[p, out, kids.get[m]];
        };
    };
    kids.deinit[];
    used.deinit[];
    return out;
}
