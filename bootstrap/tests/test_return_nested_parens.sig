// Positive test: return ((x + y) * (z - 1)) / 2
// Tests deeply nested parenthesized arithmetic expression.
// (10 + 5) = 15, (3 - 1) = 2, 15 * 2 = 30, 30 / 2 = 15
// expect-out-raw: 15

use[std.io];

declare func[calc(x[int], y[int], z[int])] return[int] {
    return ((x + y) * (z - 1)) / 2;
}

declare func[main]() return[void] {
    expr[result] = calc[10, 5, 3];
    op io.out[int][result];
}
