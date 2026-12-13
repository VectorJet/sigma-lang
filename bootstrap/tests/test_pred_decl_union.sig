// Test: declared predicate with union type annotation int | null
// The parser's parse_pred handler calls parse_type() which creates an
// AST_UNION_TYPE node from the int | null chain. The type is stored
// in AST_PRED_DECL.type_ptr but not semantically enforced — this test
// verifies the parser handles union type syntax here without crashing.
// expect-out-raw: 1

use[std.io];

declare pred[int | null][is_positive(x)] = x > 0;

declare func[main]() return[void] {
    expr[x] = 0;
    is_positive -> {
        op io.out[int][x];
    };
    !is_positive[x == 0] -> {
        op io.out[int][1];
    };
}
