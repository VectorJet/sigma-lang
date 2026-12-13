// Test: inline unnamed predicate with union type annotation pred[int | null][expr] -> { body }
// The union type annotation is parsed by parse_type() which creates an AST_UNION_TYPE node,
// but the node is discarded (AST_PRED_ARM has no type field).
// This test verifies the parser handles union type syntax in this position without crashing.
// expect-out-raw: 42

use[std.io];

declare func[main]() return[void] {
    expr[x] = 42;
    pred[int | null][x > 0] -> {
        op io.out[int][x];
    };
}
