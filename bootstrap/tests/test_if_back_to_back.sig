// Edge case: back-to-back if/elif/else chains
// expect-out-raw: 102030405060

use[std.io];

declare func[main] {
    // Chain 1
    if[1 == 1] {
        eval io.out[int][10];
    } elif[1 == 2] {
        eval io.out[int][99];
    } else {
        eval io.out[int][99];
    };

    // Chain 2
    if[1 == 2] {
        eval io.out[int][99];
    } elif[2 == 2] {
        eval io.out[int][20];
    } else {
        eval io.out[int][99];
    };

    // Chain 3
    if[1 == 2] {
        eval io.out[int][99];
    } elif[2 == 3] {
        eval io.out[int][99];
    } else {
        eval io.out[int][30];
    };

    // Chain 4 — single if no else
    if[1 == 1] {
        eval io.out[int][40];
    };

    // Chain 5 — single if no else false
    if[0 == 1] {
        eval io.out[int][99];
    };

    // Chain 6 — if/elif without else
    if[0 == 1] {
        eval io.out[int][99];
    } elif[1 == 1] {
        eval io.out[int][50];
    };

    // Chain 7 — if/elif false, no else
    if[0 == 1] {
        eval io.out[int][99];
    } elif[0 == 2] {
        eval io.out[int][99];
    };

    // Chain 8 — if/elif/elif (3-way elif)
    if[0 == 1] {
        eval io.out[int][99];
    } elif[0 == 2] {
        eval io.out[int][99];
    } elif[1 == 1] {
        eval io.out[int][60];
    };
}
