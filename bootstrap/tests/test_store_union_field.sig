// Test: store field with union type annotation int | null
// The parser's .store_field_type handler calls parse_type() which handles
// union chains via TT_PIPE. The type node is stored in AST_FIELD_DECL.type_ptr.
// expect-out-raw: 42

use[std.io];

store[container] {
    int | null [val];
}

declare func[main]() return[void] {
    op set[container[val]] = 42;
    op io.out[int][container[val]];
}
