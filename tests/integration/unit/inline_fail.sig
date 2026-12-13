// A failing check marks its test FAIL, the other tests still run, and the
// harness exits 1.
// flags: --test
// expect-out-raw:   failed: got 2, want 3\n  failed: never\nFAIL bad\nok   good\ntest result: FAILED. 1 passed; 1 failed; 0 filtered out\n
// expect-exit: 1
@test["bad"] {
    test::eq[1 + 1, 3];
    test::check[false, "never"];
}

@test["good"] {
    test::eq[2, 2];
}
