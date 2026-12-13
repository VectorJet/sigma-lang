// Positive test: dot subtype parsing (int.positive)
// The parser now handles dotted type expressions into AST_TYPE_EXPR
// with the subtype_ptr field populated.
// expect-out-raw: 5

use[std.io];

const[int.positive][x] = 5;

declare func[main]() return[void] {
    op io.out[int][x];
}
