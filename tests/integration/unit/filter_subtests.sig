// --filter a/b matches level by level (Go's -run): "parse" picks the test,
// "beta" its subtest; table rows are a level too ("rows/r/2").
// flags: --test
// args: --filter parse/beta
// expect-exit: 1
// expect-out-raw:   failed: got 1, want 2\n  --- FAIL parse/beta\nFAIL parse\ntest result: FAILED. 0 passed; 1 failed; 1 filtered out\n
func alpha[] { test::eq[1, 1]; }
func beta[] { test::eq[1, 2]; }
func row[i: i64] { test::check[i != 2, "row 2"]; }
@test["parse"] {
    test::run["alpha", alpha];
    test::run["beta", beta];
}
@test["rows"] { test::table["r", 4, row]; }
