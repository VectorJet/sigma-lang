// Positive test: return with parenthesized expression (x + y) * 2
// Tests precedence: (3 + 4) * 2 = 14, verifying parens override default precedence
// expect-out-raw: 14

use[std.io];

declare func[calc(x[int], y[int])] return[int] {
    return (x + y) * 2;
}

declare func[main]() return[void] {
    expr[result] = calc[3, 4];
    op io.out[int][result];
}
