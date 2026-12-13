// Nested if/elif/else inside if bodies
// expect-out-raw: 1020507090120140160190210

use[std.io];

declare func[main] {
    // Nested if/elif/else - inner if takes first branch
    if[1 == 1] {
        eval io.out[int][10];
        if[1 == 1] {
            eval io.out[int][20];
        } elif[0 == 1] {
            eval io.out[int][30];
        } else {
            eval io.out[int][40];
        };
    };

    // Nested if/elif/else - inner elif takes branch
    if[1 == 1] {
        eval io.out[int][50];
        if[0 == 1] {
            eval io.out[int][60];
        } elif[1 == 1] {
            eval io.out[int][70];
        } else {
            eval io.out[int][80];
        };
    };

    // Nested if/elif/else - inner else takes branch
    if[1 == 1] {
        eval io.out[int][90];
        if[0 == 1] {
            eval io.out[int][100];
        } elif[0 == 2] {
            eval io.out[int][110];
        } else {
            eval io.out[int][120];
        };
    };

    // Nested if/elif inside elif body
    if[0 == 1] {
        eval io.out[int][130];
    } elif[1 == 1] {
        eval io.out[int][140];
        if[0 == 1] {
            eval io.out[int][150];
        } elif[1 == 1] {
            eval io.out[int][160];
        };
    };

    // Nested if/elif inside else body
    if[0 == 1] {
        eval io.out[int][170];
    } elif[0 == 2] {
        eval io.out[int][180];
    } else {
        eval io.out[int][190];
        if[0 == 1] {
            eval io.out[int][200];
        } elif[1 == 1] {
            eval io.out[int][210];
        };
    };
}
