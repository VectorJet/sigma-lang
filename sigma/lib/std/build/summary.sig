/*
 * std/build/summary — what a test run or a build did, as a short paragraph
 * (std::zork::prose). `sigc test -v` and `sigc build -v` print it under the
 * receipt:
 *
 *   ✗ test ▰▰▰▰ 412/415 passed · 3 failed (0:41)
 *     412 tests passed, and 3 failed. The failures were a.sig, b.sig and c.sig
 *     in tests/diag/names. The slowest was anchors.sig at 1.8 s. 290 results
 *     came from the cache.
 *
 *   tests[...] / targets[...]   the paragraph for each, as text
 *   show[text]                  print it: through the footer sigc draws when
 *                               there is one, so it follows the receipt
 *
 * The "summary" schema orders the sentences, and a sentence with nothing to
 * say is left out.
 */

use[std::io];
use[std::core::strings];
use[std::collections::text];
use[std::process::progress];
use[std::zork::prose];
use[vector from std::collections::vector];

const NAMES: i64   = 3;   // names listed; more are only counted
const SLOW_MS: i64 = 100; // a slowest case under this says nothing
const WIDTH: i64   = 76;  // the paragraph's columns, after a two-space indent

private func cat[parts: noescape slice[str]] return[str] {
    match text::join[parts, ""] {
        Ok[s] => { return s; },
        Err[e] => { panic["summary: out of memory"]; },
    };
    return "";
}

private func num[v: i64] return[str] {
    mut b: array[u8, 24];
    expr n = strings::write_i64[b[0 until 24], v];
    return cat[[b[0 until n] as str]];
}

// "one test", "412 tests"
private func counted[n: i64, one: str, many: str] return[str] {
    if[n == 1] {
        return cat[["one ", one]];
    };
    return cat[[num[n], " ", many]];
}

// "450 ms", "1.8 s", "2 min 5 s"
func duration[ms: i64] return[str] {
    if[ms < 1000] {
        return cat[[num[ms], " ms"]];
    };
    if[ms < 60000] {
        return cat[[num[ms / 1000], ".", num[(ms % 1000) / 100], " s"]];
    };
    return cat[[num[ms / 60000], " min ", num[(ms % 60000) / 1000], " s"]];
}

// the directory every name is in, up to and including its '/', or ""
private func common_dir[names: vector[str]] return[str] {
    if[names.count[] == 0] {
        return "";
    };
    expr a     = names.get[0];
    mut n: i64 = strings::rfind_byte[a, 47 as u8] + 1;
    over[i = 1 until names.count[]] {
        expr b = names.get[i];
        limit[n > 0 && !strings::starts_with[b, a[0 until n] as str]] {
            set n = strings::rfind_byte[a[0 until n - 1] as str, 47 as u8] + 1;
        };
    };
    return a[0 until n] as str;
}

// a sentence in the past: subject np, verb
private func past[p: inout prose::Paragraph, subj: i64, verb: str] return[i64] {
    expr c = p.clause[subj, verb];
    p.tense[c, prose::PAST];
    return c;
}

// "412 tests" as a subject
private func some[p: inout prose::Paragraph, n: i64, one: str, many: str] return[i64] {
    expr h = p.name[counted[n, one, many]];
    if[n != 1] {
        p.plural[h];
    };
    return h;
}

// "3", when the noun was just said
private func count_only[p: inout prose::Paragraph, n: i64] return[i64] {
    if[n == 1] {
        return p.name["one"];
    };
    return p.plural[p.name[num[n]]];
}

// the names as a list, each without its first cut bytes
private func name_list[p: inout prose::Paragraph, names: vector[str], cut: i64] return[i64] {
    expr first = names.get[0];
    if[names.count[] == 1] {
        return p.ident[first[cut until first.len as i64] as str];
    };
    expr hs = p.list["and", []];
    over[i = 0 until names.count[]] {
        expr s = names.get[i];
        p.include[hs, p.ident[s[cut until s.len as i64] as str]];
    };
    return hs;
}

private func slowest[p: inout prose::Paragraph, parts: i64, name: str, ms: i64] {
    if[ms < SLOW_MS || name.len == 0] {
        return;
    };
    expr c = past[p, p.the["slowest"], "be"];
    p.complement_np[c, p.ident[name]];
    p.pp[c, "at", p.name[duration[ms]]];
    p.append[parts, p.tag[p.leaf[c], "slowest"]];
}

// the parts in the schema's order, as text the caller may keep
private func finished[p: inout prose::Paragraph, parts: i64] return[str] {
    p.schema["summary", "counts failures? slowest? cache?"];
    p.write[p.order["summary", parts]];
    return cat[[p.text[]]];
}

/*
 * a test run: how many cases passed, failed and were skipped, how many of the
 * results came from a cache, the failed cases' names, and the slowest case
 * ("" for none)
 */
func tests[
    passed: i64,
    failed: i64,
    skipped: i64,
    cached: i64,
    failures: vector[str],
    slow: str,
    slow_ms: i64,
] return[str] {
    mut p      = prose::paragraph[];
    expr parts = p.para[[]];
    expr says  = p.join[[]];
    if[passed + failed + skipped == 0] {
        p.append[says, p.leaf[past[p, p.plural[p.name["no tests"]], "run"]]];
    } elif[failed == 0 && skipped == 0 && passed > 1] {
        p.append[says, p.leaf[past[p, p.plural[p.name[cat[["all ", num[passed], " tests"]]]], "pass"]]];
    } else {
        // the first count carries the noun
        if[passed > 0 || failed == 0] {
            p.append[says, p.leaf[past[p, some[p, passed, "test", "tests"], "pass"]]];
        };
        if[failed > 0] {
            mut who: i64 = 0;
            if[passed > 0] {
                set who = count_only[p, failed];
            } else {
                set who = some[p, failed, "test", "tests"];
            };
            p.append[says, p.leaf[past[p, who, "fail"]]];
        };
        if[skipped > 0] {
            expr c = p.clause[0, "skip"];
            p.object[c, count_only[p, skipped]];
            p.passive[c];
            p.tense[c, prose::PAST];
            p.append[says, p.leaf[c]];
        };
    };
    p.append[parts, p.tag[says, "counts"]];

    expr n = failures.count[] as i64;
    if[n > 0] {
        expr d         = common_dir[failures];
        mut c: i64     = 0;
        mut where: str = "";
        if[d.len > 1] {
            set where = d[0 until d.len as i64 - 1] as str;
        };
        if[n == 1] {
            set c = past[p, p.the["failure"], "be"];
            p.complement_np[c, name_list[p, failures, d.len as i64]];
        } elif[n == failed && n <= NAMES] {
            set c = past[p, p.plural[p.the["failures"]], "be"];
            p.complement_np[c, name_list[p, failures, d.len as i64]];
        } elif[where.len > 0 && n == failed] {
            set c = past[p, p.plural[p.the["failures"]], "be"];
            p.complement[c, cat[["all in ", where]]];
            set where = "";
        } else {
            set c = past[p, p.the["first failure"], "be"];
            p.complement_np[c, p.ident[failures.get[0]]];
            set where = "";
        };
        if[where.len > 0] {
            p.pp[c, "in", p.name[where]];
        };
        p.append[parts, p.tag[p.leaf[c], "failures"]];
    };
    if[passed + failed > 1] {
        slowest[p, parts, slow, slow_ms];
    };
    if[cached > 0] {
        mut who: i64 = 0;
        if[cached == passed + failed && cached > 1] {
            set who = p.name["every result"];
        } else {
            set who = some[p, cached, "result", "results"];
        };
        expr c = past[p, who, "come"];
        p.pp[c, "from", p.the["cache"]];
        p.append[parts, p.tag[p.leaf[c], "cache"]];
    };
    expr out = finished[p, parts];
    p.deinit[];
    return out;
}

/*
 * a build: the targets it built and those that failed, by name, how many were
 * up to date, how many a failure kept from being built, and the slowest target
 */
func targets[built: vector[str], fresh: i64, failed: vector[str], left: i64, slow: str, slow_ms: i64] return[str] {
    mut p      = prose::paragraph[];
    expr parts = p.para[[]];
    expr says  = p.join[[]];
    expr nb    = built.count[] as i64;
    if[nb > 0] {
        expr c       = p.clause[0, "build"];
        mut who: i64 = 0;
        if[nb <= NAMES] {
            set who = name_list[p, built, 0];
        } else {
            set who = some[p, nb, "target", "targets"];
        };
        p.object[c, who];
        p.passive[c];
        p.tense[c, prose::PAST];
        p.append[says, p.leaf[c]];
    };
    if[fresh > 0] {
        mut who: i64 = 0;
        if[nb == 0 && failed.count[] == 0 && fresh > 1] {
            set who = p.plural[p.name[cat[["all ", num[fresh], " targets"]]]];
        } elif[nb > 0 && nb <= NAMES && fresh == 1] {
            set who = p.the["other target"];
        } elif[nb > 0 && nb <= NAMES] {
            set who = p.plural[p.the[cat[["other ", num[fresh], " targets"]]]];
        } else {
            set who = some[p, fresh, "target", "targets"];
        };
        expr c = past[p, who, "be"];
        p.complement[c, "up to date"];
        p.append[says, p.leaf[c]];
    };
    if[nb == 0 && fresh == 0 && failed.count[] == 0] {
        p.append[says, p.leaf[past[p, p.name["nothing"], "run"]]];
    };
    if[nb > 0 || fresh > 0 || failed.count[] == 0] {
        p.append[parts, p.tag[says, "counts"]];
    };
    if[failed.count[] > 0] {
        mut who: i64 = 0;
        if[failed.count[] as i64 <= NAMES] {
            set who = name_list[p, failed, 0];
        } else {
            set who = some[p, failed.count[] as i64, "target", "targets"];
        };
        mut h: i64 = p.leaf[past[p, who, "fail"]];
        if[left > 0] {
            expr c = p.clause[0, "build"];
            p.object[c, some[p, left, "target", "targets"]];
            p.passive[c];
            p.negate[c];
            p.tense[c, prose::PAST];
            set h = p.so[h, p.leaf[c]];
        };
        p.append[parts, p.tag[h, "failures"]];
    };
    if[nb > 1] {
        slowest[p, parts, slow, slow_ms];
    };
    expr out = finished[p, parts];
    p.deinit[];
    return out;
}

// print the paragraph under the receipt, indented and wrapped
func show[t: str] {
    mut at: i64 = 0;
    expr n      = t.len as i64;
    limit[at < n] {
        mut e: i64 = n;
        if[n - at > WIDTH] {
            set e = at + WIDTH;
            limit[e > at && t[e] != 32 as u8][e -= 1] {};
            if[e == at] {
                // a word longer than the line stays whole
                set e = at + WIDTH;
                limit[e < n && t[e] != 32 as u8][e += 1] {};
            };
        };
        expr line = cat[["  ", t[at until e] as str]];
        if[progress::on[]] {
            progress::note[line];
        } else {
            io::print[line, "\n"];
        };
        set at = e + 1;
    };
}
