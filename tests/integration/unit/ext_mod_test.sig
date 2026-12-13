// External tests (Go's _test files): every func test_xxx[] in a --test root
// is a case named xxx; test_setup / test_teardown wrap the run.
// flags: --test
// expect-out-raw: setup\nok   area\nok   square\nteardown\ntest result: ok. 2 passed; 0 failed; 0 filtered out\n
use[std::io];
use[ext_mod];
func test_setup[] { io::print["setup\n"]; }
func test_teardown[] { io::print["teardown\n"]; }
func test_area[] { test::eq[ext_mod::area[2, 3], 6]; }
func test_square[] { test::eq[ext_mod::area[4, 4], 16]; }
func helper[x: i64] return[i64] { return x; }
