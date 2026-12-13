// Positive test: vec[byte] type annotation parsing
// Tests that parse_type handles the vec[<inner_type>] syntax
// by recursively parsing the inner type and storing it in AST_TYPE_EXPR.subtype_ptr.
// expect-out-raw: 1

use[std.io];

// Declare a function with vec[byte] parameter type annotation
// This exercises parse_type -> bracket handling -> recursive parse_type
declare func[process(x[vec[byte]])] return[void] {
    // body empty — just tests type parsing and resolution
}

declare func[main]() return[void] {
    op io.out[int][1];
}
