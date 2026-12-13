// Positive test: basic return <expr> functionality
// Tests that 'return 42;' inside a function works correctly:
// type-checks the expression and jumps to the epilogue.
// expect-out-raw: 42

use[std.io];

declare func[get_val()] return[int] {
    return 42;
}

declare func[main]() return[void] {
    expr[x] = get_val[];
    op io.out[int][x];
}
