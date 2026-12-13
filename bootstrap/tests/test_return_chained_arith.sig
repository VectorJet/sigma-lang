// Positive test: return x + y * z - 1
// Sigma has standard precedence: *, /, % (prec 20) > +, - (prec 10)
// So this parses as x + (y * z) - 1, not ((x + y) * z) - 1
// With x=3, y=4, z=5: 3 + (4 * 5) - 1 = 3 + 20 - 1 = 22
// expect-out-raw: 22

use[std.io];

declare func[calc(x[int], y[int], z[int])] return[int] {
    return x + y * z - 1;
}

declare func[main]() return[void] {
    expr[result] = calc[3, 4, 5];
    op io.out[int][result];
}
