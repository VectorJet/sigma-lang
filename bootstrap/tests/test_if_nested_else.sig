// Nested if/else inside if body
// expect-out-raw: 102040608090130140

use[std.io];

declare func[main] {
    // Nested if/else - outer true, inner true branch
    if[1 == 1] {
        eval io.out[int][10];
        if[1 == 1] {
            eval io.out[int][20];
        } else {
            eval io.out[int][30];
        };
    };

    // Nested if/else - outer true, inner false (takes else)
    if[1 == 1] {
        eval io.out[int][40];
        if[0 == 1] {
            eval io.out[int][50];
        } else {
            eval io.out[int][60];
        };
    };

    // Nested if/else inside elif body
    if[0 == 1] {
        eval io.out[int][70];
    } elif[1 == 1] {
        eval io.out[int][80];
        if[1 == 1] {
            eval io.out[int][90];
        } else {
            eval io.out[int][100];
        };
    };

    // Nested if/else inside else body
    if[0 == 1] {
        eval io.out[int][110];
    } elif[0 == 2] {
        eval io.out[int][120];
    } else {
        eval io.out[int][130];
        if[1 == 1] {
            eval io.out[int][140];
        } else {
            eval io.out[int][150];
        };
    };
}
