// test_if.sig — verifies if/elif/else constructs
// NOTE: const inside function body doesn't initialize (pre-existing BSS bug)
// So we use literal values directly.
// expect-out-raw: 4210040050090013001400

use[std.io];

declare func[main] {
    // Test 1: if[true] executes body
    if[1 == 1] {
        eval io.out[int][42];
    };

    // Test 2: if[false] skips body
    if[0 == 1] {
        eval io.out[int][99];
    };

    // Test 3: if/else — true branch
    if[1 == 1] {
        eval io.out[int][100];
    } else {
        eval io.out[int][200];
    };

    // Test 4: if/else — false branch
    if[0 == 1] {
        eval io.out[int][300];
    } else {
        eval io.out[int][400];
    };

    // Test 5: if/elif/else — first true
    if[1 == 1] {
        eval io.out[int][500];
    } elif[1 == 2] {
        eval io.out[int][600];
    } else {
        eval io.out[int][700];
    };

    // Test 6: if/elif/else — elif true
    if[1 == 2] {
        eval io.out[int][800];
    } elif[2 == 2] {
        eval io.out[int][900];
    } else {
        eval io.out[int][1000];
    };

    // Test 7: if/elif/else — else branch
    if[1 == 2] {
        eval io.out[int][1100];
    } elif[2 == 3] {
        eval io.out[int][1200];
    } else {
        eval io.out[int][1300];
    };

    // Test 8: if-only with nested eval
    if[1 == 1] {
        eval io.out[int][1400];
    };
}
