// Test: store field with three-element union type annotation int | str | null
// The parser should handle the chained '|' syntax creating a nested
// AST_UNION_TYPE: ((int | str) | null).
// expect-out-raw: 42

use[std.io];

store[container] {
    int | str | null [val];
}

declare func[main]() return[void] {
    op set[container[val]] = 42;
    op io.out[int][container[val]];
}
