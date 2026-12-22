// std::zork::prose: clauses, pronouns, aggregation, relations and schemas.
// flags: --test
// args: -q
// expect-out: test result: ok. 6 passed; 0 failed; 0 filtered out
use[std::zork::prose];
use[std::collections::text];

func test_clauses[] {
    mut p   = prose::paragraph[];
    expr c1 = p.clause[p.ident["fill"], "take"];
    p.object[c1, p.name["ownership"]];
    p.pp[c1, "of", p.ident["s"]];
    p.write[p.leaf[c1]];
    expr c2 = p.clause[0, "use"];
    p.passive[c2];
    p.object[c2, p.ident["s"]];
    p.modal[c2, "can"];
    p.negate[c2];
    p.pp[c2, "after", p.the["call"]];
    expr c3 = p.clause[p.pronoun[3, true, prose::THEY], "give"];
    p.indirect[c3, p.pronoun[3, false, prose::SHE]];
    p.object[c3, p.a["apple"]];
    p.tense[c3, prose::FUTURE];
    p.negate[c3];
    expr c4 = p.clause[p.pronoun[3, false, prose::IT], "run"];
    p.perfect[c4];
    p.progressive[c4];
    p.tense[c4, prose::PAST];
    expr c5 = p.clause[0, "move"];
    p.imperative[c5];
    p.negate[c5];
    p.object[c5, p.ident["x"]];
    expr c6 = p.clause[p.ident["v"], "be"];
    p.adverb[c6, "always"];
    p.negate[c6];
    p.complement[c6, "sorted"];
    p.write[p.para[[p.leaf[c2], p.leaf[c3], p.leaf[c4], p.leaf[c5], p.leaf[c6]]]];
    test::eq_str[p.text[], "fill takes ownership of s. s cannot be used after the call. They will not give her an apple. It had been running. Do not move x. v is not always sorted."];
    p.deinit[];
}

func test_pronouns[] {
    mut p    = prose::paragraph[];
    expr ada = p.entity["Ada", "pilot", prose::SHE];
    expr eve = p.entity["Eve", "engineer", prose::SHE];
    expr bob = p.entity["Bob", "engineer", prose::HE];
    expr a   = p.clause[p.mention[ada], "greet"];
    p.object[a, p.mention[eve]];
    p.tense[a, prose::PAST];
    expr b = p.clause[p.mention[ada], "like"];
    p.object[b, p.mention[eve]];
    p.tense[b, prose::PAST];
    p.write[p.para[[p.leaf[a], p.leaf[b]]]];
    test::eq_str[p.text[], "Ada greeted Eve. She liked Eve."];
    p.clear[];
    expr c = p.clause[p.mention[ada], "greet"];
    p.object[c, p.mention[bob]];
    p.tense[c, prose::PAST];
    expr d = p.clause[p.mention[ada], "like"];
    p.object[d, p.mention[bob]];
    p.tense[d, prose::PAST];
    expr e = p.clause[p.mention[bob], "smile"];
    p.tense[e, prose::PAST];
    p.write[p.para[[p.leaf[c], p.leaf[d], p.leaf[e]]]];
    test::eq_str[p.text[], "Ada greeted Bob. She liked him. He smiled."];
    p.deinit[];
}

func test_aggregation[] {
    mut p     = prose::paragraph[];
    expr fill = p.entity["fill", "function", prose::IT];
    expr a    = p.clause[p.intro[fill], "take"];
    p.object[a, p.ident["n"]];
    expr b = p.clause[p.mention[fill], "take"];
    p.object[b, p.ident["out"]];
    expr c = p.clause[p.mention[fill], "take"];
    p.object[c, p.ident["r"]];
    expr d = p.clause[p.mention[fill], "return"];
    p.object[d, p.a["count"]];
    p.write[p.join[[p.leaf[a], p.leaf[b], p.leaf[c], p.leaf[d]]]];
    expr e = p.clause[p.mention[fill], "require"];
    p.complement[e, "that n is positive and at most 10"];
    expr f = p.clause[p.mention[fill], "ensure"];
    p.complement[f, "that the result is between 0 and n"];
    p.write[p.join[[p.leaf[e], p.leaf[f]]]];
    test::eq_str[p.text[], "The function fill takes n, out and r and returns a count. It requires that n is positive and at most 10, and it ensures that the result is between 0 and n."];
    p.deinit[];
}

func test_relations[] {
    mut p   = prose::paragraph[];
    expr x  = p.entity["x", "", prose::IT];
    expr d  = p.clause[0, "declare"];
    p.object[d, p.mention[x]];
    p.passive[d];
    p.tense[d, prose::PAST];
    p.pp[d, "without", p.name["mut"]];
    expr c = p.clause[p.mention[x], "change"];
    p.modal[c, "can"];
    p.negate[c];
    p.write[p.so[p.leaf[d], p.leaf[c]]];
    expr key = p.entity["the key", "", prose::IT];
    expr t   = p.clause[0, "take"];
    p.imperative[t];
    p.object[t, p.mention[key]];
    expr o = p.clause[0, "open"];
    p.imperative[o];
    p.object[o, p.the["door"]];
    p.pp[o, "with", p.mention[key]];
    p.write[p.seq[[p.leaf[t], p.leaf[o]]]];
    expr m = p.entity["median", "", prose::IT];
    expr pu = p.clause[p.mention[m], "be"];
    p.complement[pu, "pure"];
    expr pa = p.clause[p.mention[m], "panic"];
    p.modal[pa, "may"];
    p.write[p.although[p.leaf[pu], p.leaf[pa]]];
    test::eq_str[p.text[], "x was declared without mut, so it cannot change. First take the key, then open the door with it. Although median is pure, it may panic."];
    p.deinit[];
}

func test_schema[] {
    mut p = prose::paragraph[];
    p.schema["summary", "counts failures? slowest? cache?"];
    expr all = p.join[[
        p.tag[p.words["290 results came from the cache"], "cache"],
        p.tag[p.words["412 tests passed and 3 failed"], "counts"],
        p.tag[p.words["the slowest was yaml::anchors at 1.8 s"], "slowest"],
    ]];
    p.write[p.order["summary", all]];
    test::eq_str[p.text[], "412 tests passed and 3 failed. The slowest was yaml::anchors at 1.8 s. 290 results came from the cache."];
    p.deinit[];
}

func test_words_and_wrap[] {
    mut p = prose::paragraph[];
    expr s = p.clause[p.the["fields"], "hold"];
    p.object[s, p.list["and", [p.a["hour"], p.a["unit"], p.a["SSA value"], p.a["UTF-8 string"]]]];
    p.write[p.leaf[s]];
    expr r = p.clause[p.pronoun[3, true, prose::THEY], "meet"];
    p.tense[r, prose::PAST];
    p.write[p.leaf[r]];
    test::eq_str[p.text[], "The fields holds an hour, a unit, an SSA value and a UTF-8 string. They met."];
    match p.wrapped[30] {
        Ok[w] => {
            test::eq_str[w[..], "The fields holds an hour, a\nunit, an SSA value and a UTF-8\nstring. They met."];
            text::free[w];
        },
        Err[e] => { test::check[false, "wrap failed"]; },
    };
    p.deinit[];
}
