// Positive test: return <binary_expr> with arithmetic expression
// Tests that 'return x + 1;' evaluates the binary expression,
// type-checks it against the declared return type, and returns the result.
// expect-out-raw: 6

use[std.io];

declare func[add_one(x[int])] return[int] {
    return x + 1;
}

declare func[main]() return[void] {
    expr[y] = add_one[5];
    op io.out[int][y];
}
