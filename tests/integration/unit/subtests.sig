// run[] subtests, table[] cases and cleanup[] (last registered first); a
// failing subtest fails its parent.
// flags: --test
// expect-exit: 1
// expect-out-raw:   --- ok   subs/one\n  failed: got 1, want 2\n  --- FAIL subs/two\ncleanup 2\ncleanup 1\nFAIL subs\n  failed: even\n  --- FAIL tables/even/1\nFAIL tables\n  skip: not on this target\nSKIP skipped\ntest result: FAILED. 1 passed; 2 failed; 0 filtered out\n
use[std::io];
func sq[x: i64] return[i64] { return x * x; }
func want[i: i64] { test::eq[sq[i], i * i]; }
func even[i: i64] { test::check[i % 2 == 0, "even"]; }
func a1[] { test::eq[1, 1]; }
func a2[] { test::eq[1, 2]; }
func bye[] { io::print["cleanup 1\n"]; }
func bye2[] { io::print["cleanup 2\n"]; }
@test["subs"] {
    test::cleanup[bye];
    test::cleanup[bye2];
    test::run["one", a1];
    test::run["two", a2];
}
@test["tables"] {
    test::table["sq", 3, want];
    test::table["even", 3, even];
}
@test["skipped"] {
    test::skip["not on this target"];
}
