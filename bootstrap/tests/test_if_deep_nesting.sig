// Edge case: deeply nested if/elif/else at 5 levels
// expect-out-raw: 123456789

use[std.io];

declare func[main] {
    // Level 1: outer if
    if[1 == 1] {
        eval io.out[int][1];
        // Level 2
        if[1 == 1] {
            eval io.out[int][2];
            // Level 3
            if[1 == 1] {
                eval io.out[int][3];
                // Level 4
                if[1 == 1] {
                    eval io.out[int][4];
                    // Level 5
                    if[1 == 1] {
                        eval io.out[int][5];
                    } else {
                        eval io.out[int][99];
                    };
                    eval io.out[int][6];
                } else {
                    eval io.out[int][99];
                };
                eval io.out[int][7];
            } else {
                eval io.out[int][99];
            };
            eval io.out[int][8];
        } else {
            eval io.out[int][99];
        };
        eval io.out[int][9];
    } else {
        eval io.out[int][99];
    };
}
