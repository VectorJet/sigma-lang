// Edge case: empty if bodies, empty elif bodies, empty else bodies
// expect-out-raw: 10203040506070

use[std.io];

declare func[main] {
    // Empty if body
    eval io.out[int][10];
    if[1 == 1] {
    };
    eval io.out[int][20];

    // Empty elif body
    if[0 == 1] {
        eval io.out[int][99];
    } elif[1 == 1] {
    } else {
        eval io.out[int][99];
    };
    eval io.out[int][30];

    // Empty else body
    if[0 == 1] {
        eval io.out[int][99];
    } else {
    };
    eval io.out[int][40];

    // Empty if with elif with body
    if[0 == 1] {
    } elif[1 == 1] {
        eval io.out[int][50];
    } else {
        eval io.out[int][99];
    };

    // Empty elif with fall-through to else
    if[0 == 1] {
        eval io.out[int][99];
    } elif[0 == 2] {
    } else {
        eval io.out[int][60];
    };

    // Multiple consecutive empty ifs
    if[0 == 1] {};
    if[0 == 2] {};
    if[0 == 3] {};
    eval io.out[int][70];
}
