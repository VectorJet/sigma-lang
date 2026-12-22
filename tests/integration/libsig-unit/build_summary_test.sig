// std::build::summary: the closing paragraphs of sigc test -v / sigc build -v.
// flags: --test
// args: -q
// expect-out: test result: ok. 3 passed; 0 failed; 0 filtered out
use[std::build::summary];
use[std::alloc::heap];
use[vector, vector_new from std::collections::vector];

func names[xs: noescape slice[str]] return[vector[str]] {
    mut v = vector_new[str][heap::default_allocator[]];
    over[i = 0 until xs.len as i64] {
        match v.push[xs[i]] {
            Ok[n] => {},
            Err[e] => { test::fail["out of memory"]; },
        };
    };
    return v;
}

func test_runs[] {
    test::eq_str[summary::tests[412, 0, 0, 290, names[[]], "yaml::anchors", 1870], "All 412 tests passed. The slowest was yaml::anchors at 1.8 s. 290 results came from the cache."];
    test::eq_str[summary::tests[9, 2, 1, 0, names[["d/x/a.sig", "d/x/b.sig"]], "", 0], "9 tests passed, 2 failed, and one was skipped. The failures were a.sig and b.sig in d/x."];
    test::eq_str[summary::tests[1, 1, 0, 0, names[["d/a.sig"]], "d/a.sig", 125000], "One test passed, and one failed. The failure was a.sig in d. The slowest was d/a.sig at 2 min 5 s."];
    test::eq_str[summary::tests[0, 4, 0, 0, names[["d/x/a", "d/x/b", "d/y/c", "d/y/e"]], "", 0], "4 tests failed. The failures were all in d."];
    test::eq_str[summary::tests[3, 4, 0, 1, names[["a", "b", "c", "e"]], "a", 50], "3 tests passed, and 4 failed. The first failure was a. One result came from the cache."];
    test::eq_str[summary::tests[1, 0, 0, 0, names[[]], "a", 5000], "One test passed."];
    test::eq_str[summary::tests[7, 0, 0, 7, names[[]], "", 0], "All 7 tests passed. Every result came from the cache."];
    test::eq_str[summary::tests[0, 0, 0, 0, names[[]], "", 0], "No tests ran."];
}

func test_builds[] {
    test::eq_str[summary::targets[names[[]], 88, names[[]], 0, "", 0], "All 88 targets were up to date."];
    test::eq_str[summary::targets[names[["sigc", "sigil"]], 86, names[[]], 0, "sigc", 28040], "sigc and sigil were built, and the other 86 targets were up to date. The slowest was sigc at 28.0 s."];
    test::eq_str[summary::targets[names[["app"]], 1, names[[]], 0, "app", 900], "app was built, and the other target was up to date."];
    test::eq_str[summary::targets[names[["a", "b", "c", "d"]], 0, names[[]], 0, "", 0], "4 targets were built."];
    test::eq_str[summary::targets[names[[]], 2, names[["app"]], 3, "", 0], "2 targets were up to date. app failed, so 3 targets were not built."];
}

func test_durations[] {
    test::eq_str[summary::duration[450], "450 ms"];
    test::eq_str[summary::duration[1870], "1.8 s"];
    test::eq_str[summary::duration[61000], "1 min 1 s"];
}
