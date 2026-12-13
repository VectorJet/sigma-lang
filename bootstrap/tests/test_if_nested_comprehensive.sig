// Comprehensive nested if/elif/else test
// expect-out-raw: 1020405090100110130140150160170

use[std.io];

declare func[main] {
    // Test 1: if with eval + nested if
    if[1 == 1] {
        eval io.out[int][10];
        if[1 == 1] {
            eval io.out[int][20];
        };
    };

    // Test 2: if/elif with nested if in elif
    if[0 == 1] {
        eval io.out[int][30];
    } elif[1 == 1] {
        eval io.out[int][40];
        if[1 == 1] {
            eval io.out[int][50];
        };
    } else {
        eval io.out[int][60];
    };

    // Test 3: if/elif/else with nested if in else
    if[0 == 1] {
        eval io.out[int][70];
    } elif[0 == 2] {
        eval io.out[int][80];
    } else {
        eval io.out[int][90];
        if[1 == 1] {
            eval io.out[int][100];
        };
    };

    // Test 4: Nested if that is false
    if[1 == 1] {
        eval io.out[int][110];
        if[0 == 1] {
            eval io.out[int][120];
        };
        eval io.out[int][130];
    };

    // Test 5: Deeply nested (3 levels)
    if[1 == 1] {
        if[1 == 1] {
            if[1 == 1] {
                eval io.out[int][140];
            };
        };
    };

    // Test 6: Multiple sequential nested ifs
    if[1 == 1] {
        eval io.out[int][150];
        if[1 == 1] {
            eval io.out[int][160];
        };
        if[1 == 1] {
            eval io.out[int][170];
        };
    };
}
