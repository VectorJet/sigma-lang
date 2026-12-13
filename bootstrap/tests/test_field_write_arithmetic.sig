// Named field write then use fields in arithmetic expressions
// Tests: write values, then read them back and compute with them
// expect-out-raw: 183604099128

use[std.io];

store[point] {
    var[x];
    var[y];
}

declare func[main]() return[void] {
    expr[p] = point[x = 1, y = 2];

    // Write initial values
    op set[p.x] = 30;
    op set[p.y] = 12;

    // Field - field
    expr[diff] = p.x - p.y;
    op io.out[int][diff];

    // Field * field
    expr[prod] = p.x * p.y;
    op io.out[int][prod];

    // Field + constant
    expr[plus] = p.x + 10;
    op io.out[int][plus];

    // Field < field (comparison)
    if[p.x > p.y] {
        op io.out[int][99];
    }

    // Write and immediately use in same expression
    op set[p.x] = 7;
    op set[p.y] = 5;
    expr[sum] = p.x + p.y;
    op io.out[int][sum];

    // Chained field arithmetic
    op set[p.x] = 2;
    op set[p.y] = 3;
    expr[chained] = p.x * p.y + p.x;
    op io.out[int][chained];
}
