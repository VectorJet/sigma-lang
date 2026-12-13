// Test: null as an expression literal value
// null resolves to 0 (null pointer) at runtime
// expect-out-raw: 0

use[std.io];

declare func[main]() return[void] {
    expr[x] = null;
    op io.out[int][x];
}
