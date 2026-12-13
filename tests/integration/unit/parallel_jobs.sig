// -j N runs each test in its own process: output stays in order, a crash
// fails only that test, skips and failures are counted as usual.
// flags: --test
// args: -j 3 -q
// expect-exit: 1
// expect-out-raw:   failed: got 1, want 2\nFAIL bad\n  skip: later\nSKIP skipped\n[Zork][Runtime] error[R001]: Array index out of bounds (index 5, length 4)\n  --> tests/integration/unit/parallel_jobs.sig:13:11\nFAIL crash (exit code 1)\ntest result: FAILED. 4 passed; 2 failed; 0 filtered out\n
@test["one"] { test::eq[1, 1]; }
@test["bad"] { test::eq[1, 2]; }
@test["skipped"] { test::skip["later"]; }
mut G_i: i64 = 5;
@test["crash"] {
    mut a: array[i64, 4];
    set a[G_i] = 1;
}
@test["two"] { test::eq[2, 2]; }
@test["three"] { test::eq[3, 3]; }
