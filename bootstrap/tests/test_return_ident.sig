// Positive test: return <ident> where ident is a variable
// Tests that 'return x;' inside a function evaluates the identifier,
// type-checks it against the declared return type, and returns the value.
// expect-out-raw: 7

use[std.io];

declare func[dbl(x[int])] return[int] {
    return x;
}

declare func[main]() return[void] {
    expr[y] = dbl[7];
    op io.out[int][y];
}
