// A custom harness (Rust's harness = false): test_harness[] gets the cases
// collected and decides what to run and what to return.
// flags: --test
// expect-exit: 7
// expect-out-raw: 3 cases\ncase 0: a\ncase 1: b\nbench 2: c\nok   b\ntest result: ok. 1 passed; 0 failed; 0 filtered out\n
use[std::io];
@test["a"] { test::eq[1, 2]; }
@test["b"] { test::eq[1, 1]; }
@bench["c"] { test::eq[1, 1]; }
func test_harness[] return[i64] {
    io::print[test::count[], " cases\n"];
    mut i: i64 = 0;
    limit[i < test::count[]][i += 1] {
        if[test::is_bench[i]] {
            io::print["bench ", i, ": ", test::name[i], "\n"];
        } else {
            io::print["case ", i, ": ", test::name[i], "\n"];
        };
    };
    test::run_case[1];
    test::finish[];
    return 7;
}
