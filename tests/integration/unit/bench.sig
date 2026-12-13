// bench "name" { } items run only with --bench; --benchtime 0 runs each body
// once (deterministic output); --list marks them.
// flags: --test
// args: --bench --benchtime 0 -q
// expect-out-raw: bench fib20: 1 iters\nbench bytes: 1 iters\nbench ext: 1 iters\ntest result: ok. 1 passed; 0 failed; 0 filtered out\n
func fib[n: i64] return[i64] { if[n < 2] { return n; }; return fib[n - 1] + fib[n - 2]; }
func bench_ext[] { fib[3]; }
@test["fib"] { test::eq[fib[10], 55]; }
@bench["fib20"] { fib[20]; }
@bench["bytes"] { test::bytes[4096]; }
