// Compound logical conditions in limit condition slots.
// expect-out-raw: 012012

use[std.io];

declare func[main]() return[void] {
    // && stops when either comparison becomes false.
    expr[i] = 0;
    limit[][i < 5 && i != 3][i += 1] {
        eval io.out[int][i];
    };

    // || continues while either comparison remains true.
    expr[j] = 0;
    limit[][j < 2 || j == 2][j += 1] {
        eval io.out[int][j];
    };
}
