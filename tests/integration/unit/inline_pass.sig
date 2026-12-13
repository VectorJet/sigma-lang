// test "name" { ... } items (std::test): a test build runs each through the
// harness; tests see the module's private functions; main is replaced.
// flags: --test
// expect-out-raw: ok   adds\nok   private access\ntest result: ok. 2 passed; 0 failed; 0 filtered out\n
// expect-exit: 0
func add[a: i64, b: i64] return[i64] { return a + b; }
func secret[] return[i64] { return 41; }
func main[] return[i64] { return 9; }

@test["adds"] {
    test::eq[add[2, 2], 4];
}

@test["private access"] {
    test::eq[secret[] + 1, 42];
    test::eq_str["ab", "ab"];
    test::check[add[0, 0] == 0, "zero"];
}
