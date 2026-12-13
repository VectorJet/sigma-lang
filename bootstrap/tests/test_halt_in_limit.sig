// test_halt_in_limit.sig — verifies standalone halt; inside a limit loop body
// The loop starts iteration, prints "iter\n", then halt; skips remaining iterations and code after.
// Expected output: "iter\n" (exit code 1)
// expect-halt
// expect-out-raw: iter\n

use[std.io];

declare func[main] {
    limit[i = 0][i < 3][i += 1] {
        op io.out[str]["iter\n"];
        halt;
    };
    op io.out[str]["after loop\n"];
}
