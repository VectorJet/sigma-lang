// Edge case: if with compound logical conditions (and/or)
// expect-out-raw: 1020304050607080

use[std.io];

declare func[main] {
    // if[x == 1 && y == 2]
    expr[x] = 1;
    expr[y] = 2;
    if[x == 1 && y == 2] {
        eval io.out[int][10];
    };

    // if[x == 0 && y == 2] (first false)
    if[x == 0 && y == 2] {
        eval io.out[int][99];
    } else {
        eval io.out[int][20];
    };

    // if[x == 1 || y == 0] (first true, short-circuit)
    if[x == 1 || y == 0] {
        eval io.out[int][30];
    } else {
        eval io.out[int][99];
    };

    // if[x == 0 || y == 2] (first false, second true)
    if[x == 0 || y == 2] {
        eval io.out[int][40];
    } else {
        eval io.out[int][99];
    };

    // if[x == 0 || y == 0] (both false)
    if[x == 0 || y == 0] {
        eval io.out[int][99];
    } else {
        eval io.out[int][50];
    };

    // Comparison expression: less than
    if[x < 5 && y >= 2] {
        eval io.out[int][60];
    };

    // Comparison expression: not equal
    if[x != 0 && y != 3] {
        eval io.out[int][70];
    };

    // if with nested and/or
    if[x == 1 && y == 2 || x == 0] {
        eval io.out[int][80];
    };
}
