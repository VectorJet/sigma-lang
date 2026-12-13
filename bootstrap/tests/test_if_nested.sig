// expect-out-raw: 4299

use[std.io];

declare func[main] {
    // Nested if: outer true, inner true
    if[1 == 1] {
        eval io.out[int][42];
        if[1 == 1] {
            eval io.out[int][99];
        };
    };
}
