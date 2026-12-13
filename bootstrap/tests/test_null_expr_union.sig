// Test: null literal in expression binding (expr[x] = null) and null assigned to
// a union-typed store field (int | null). Verifies that null (KIND_NULL) is
// handled by the parser, semantic checker, and codegen without errors,
// and that null evaluates to 0 at runtime in both contexts.
// expect-out-raw: 00

use[std.io];

store[container] {
    int | null [val];
}

declare func[main]() return[void] {
    expr[x] = null;
    op set[container[val]] = null;
    op io.out[int][x];
    op io.out[int][container[val]];
}
