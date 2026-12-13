// ──────────────────────────────────────────────────────────────
// Test: eval with type annotations (num, bool, void, any, sym)
//
// Spec §9: eval supports optional type annotations that describe
// the return type of the evaluated expression.
// The annotation is metadata for the semantic checker — codegen
// ignores it and just calls the target function.
// ──────────────────────────────────────────────────────────────
// expect-out-raw: num:42\nbool:ok\nvoid:ok\nany:ok\nsym:ok\n

use[std.io];

declare func[main]() return[void] {
    eval num io.out[str]["num:42\n"];
    eval bool io.out[str]["bool:ok\n"];
    eval void io.out[str]["void:ok\n"];
    eval any io.out[str]["any:ok\n"];
    eval sym io.out[str]["sym:ok\n"];
}
