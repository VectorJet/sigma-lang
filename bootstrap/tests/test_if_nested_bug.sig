// Minimal repro: 1 preceding if + nested if
// expect-out-raw: 10999

use[std.io];

declare func[main] {
    // 1 preceding if
    if[1 == 1] { eval io.out[int][10]; };
    // Nested if
    if[1 == 1] {
        if[1 == 1] {
            eval io.out[int][999];
        };
    };
}
