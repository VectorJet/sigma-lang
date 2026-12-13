// Without --bench, benchmarks are listed but not run.
// flags: --test
// args: --list
// expect-out-raw: fib\nfib20 (bench)\n
func fib[n: i64] return[i64] { if[n < 2] { return n; }; return fib[n - 1] + fib[n - 2]; }
@test["fib"] { test::eq[fib[10], 55]; }
@bench["fib20"] { fib[20]; }
