// External tests under -j: the cases run in child processes, and teardown
// waits for all of them (it prints after the last result).
// flags: --test
// args: -j 2
// expect-out-raw: setup\nok   area\nok   square\nteardown\ntest result: ok. 2 passed; 0 failed; 0 filtered out\n
use[std::io];
use[ext_mod];
func test_setup[] { io::print["setup\n"]; }
func test_teardown[] { io::print["teardown\n"]; }
func test_area[] { test::eq[ext_mod::area[2, 3], 6]; }
func test_square[] { test::eq[ext_mod::area[4, 4], 16]; }
func helper[x: i64] return[i64] { return x; }
