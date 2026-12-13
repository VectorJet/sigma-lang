// @test[...] options: skip, should_fail, timeout, targets.
// flags: --test
// expect-exit: 1
// expect-out-raw: ok   plain\nSKIP later (not written yet)\nok   expected failure\n  failed: should_fail, but no check failed\nFAIL wrongly passes\nok   quick\nFAIL spins (timed out after 100 ms)\nSKIP nowhere (targets: sparc64)\nok   everywhere\ntest result: FAILED. 4 passed; 2 failed; 2 ignored; 0 filtered out\n
@test["plain"] { test::eq[1, 1]; }
@test["later", skip = "not written yet"] { test::eq[1, 2]; }
@test["expected failure", should_fail] { test::eq[1, 2]; }
@test["wrongly passes", should_fail = true] { test::eq[1, 1]; }
@test["quick", timeout = 2000] { test::eq[2, 2]; }
@test["spins", timeout = 100] {
    mut i: i64 = 0;
    limit[i >= 0][i += 1] {};
}
@test["nowhere", targets = [sparc64]] { this would not even parse as Sigma }
@test["everywhere", targets = [amd64, arm64, riscv64, rv64],] { test::eq[3, 3]; }
