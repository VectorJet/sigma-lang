// Edge case: if/elif/else inside loops, break inside if bodies
// expect-out-raw: 1010102030309930304050505060707080

use[std.io];

declare func[main] {
    // break inside if body
    limit[i = 0][i < 5][i += 1] {
        eval io.out[int][10];
        if[i == 2] {
            break;
        };
    };
    eval io.out[int][20];

    // break inside elif body
    limit[j = 0][j < 5][j += 1] {
        eval io.out[int][30];
        if[j == 1] {
            eval io.out[int][99];
        } elif[j == 3] {
            break;
        };
    };
    eval io.out[int][40];

    // break inside else body
    limit[k = 0][k < 5][k += 1] {
        if[k < 3] {
            eval io.out[int][50];
        } else {
            break;
        };
    };
    eval io.out[int][60];

    // Nested if inside loop body with break at multiple levels
    limit[m = 0][m < 5][m += 1] {
        eval io.out[int][70];
        if[m == 1] {
            break;
        };
    };
    eval io.out[int][80];
}
