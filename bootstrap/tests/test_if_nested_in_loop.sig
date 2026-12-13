// Nested if/elif/else with variable mutation
// expect-out-raw: 10122130

use[std.io];

declare func[main] {
    expr[r1] = 0;

    // Process value 1: x<3 -> r1=10
    if[1 < 5] {
        if[1 < 3] {
            expr[r1] = 10;
        } elif[1 < 4] {
            expr[r1] = 11;
        } else {
            expr[r1] = 12;
        };
    } elif[1 < 8] {
        if[1 < 6] {
            expr[r1] = 20;
        } elif[1 < 7] {
            expr[r1] = 21;
        } else {
            expr[r1] = 22;
        };
    } else {
        expr[r1] = 30;
    };
    eval io.out[int][r1];

    // Process value 4: x>=4 and x<5 -> r1=12
    expr[r1] = 0;
    if[4 < 5] {
        if[4 < 3] {
            expr[r1] = 10;
        } elif[4 < 4] {
            expr[r1] = 11;
        } else {
            expr[r1] = 12;
        };
    } elif[4 < 8] {
        if[4 < 6] {
            expr[r1] = 20;
        } elif[4 < 7] {
            expr[r1] = 21;
        } else {
            expr[r1] = 22;
        };
    } else {
        expr[r1] = 30;
    };
    eval io.out[int][r1];

    // Process value 6: x>=5 and x<8, x<6 -> r1=20
    expr[r1] = 0;
    if[6 < 5] {
        expr[r1] = 99;
    } elif[6 < 8] {
        if[6 < 6] {
            expr[r1] = 20;
        } elif[6 < 7] {
            expr[r1] = 21;
        } else {
            expr[r1] = 22;
        };
    } else {
        expr[r1] = 99;
    };
    eval io.out[int][r1];

    // Process value 9: x>=8, x<10 -> r1=30
    expr[r1] = 0;
    if[9 < 5] {
        expr[r1] = 99;
    } elif[9 < 8] {
        expr[r1] = 99;
    } else {
        if[9 < 10] {
            expr[r1] = 30;
        } elif[9 == 10] {
            expr[r1] = 31;
        } else {
            expr[r1] = 32;
        };
    };
    eval io.out[int][r1];
}
