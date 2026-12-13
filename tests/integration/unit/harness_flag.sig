// --harness f (what build.sig's harness = f passes): f gets the collected
// cases and its result is the exit code (book 27.11.6).
// flags: --harness runner
// expect-exit: 3
// expect-out-raw: 2 cases\n
use[std::io];
@test["a"] { test::eq[1, 1]; }
@bench["b"] { test::eq[1, 1]; }
func runner[] return[i64] {
    io::print[test::count[], " cases\n"];
    return 3;
}
