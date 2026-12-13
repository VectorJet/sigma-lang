// book 27.11.6: test targets in build.sig
use[std::io];
func add[a: i64, b: i64] return[i64] { return a + b; }
@test["adds"] { test::eq[add[1, 2], 3]; }
@test["zero"] { test::eq[add[0, 0], 0]; }
func my_runner[] return[i64] {
    io::print["runner sees ", test::count[], "\n"];
    test::run_case[1];
    test::finish[];
    return 5;
}
