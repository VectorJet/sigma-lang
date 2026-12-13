// Test: semantic analysis -- mutating an immutable expr binding should be rejected
// Currently there is no semantic analysis phase, so the compiler lets this through.
// A semantic analyzer would detect that x is immutable and reject op set[x].
// expect-error: 1 error[S009]
// expect-out-raw: 99\n

use[std.io];

declare func[main]() return[void] {
    expr[x] = 10;
    op set[x] = 99;
    eval println[x];
}
