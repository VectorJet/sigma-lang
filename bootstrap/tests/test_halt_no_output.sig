// test_halt_no_output.sig — verifies standalone halt; with no preceding output
// halt; at the very start of main — no output should be produced.
// Expected output: "" (exit code 1)
// expect-halt
// expect-out-raw: 

use[std.io];

declare func[main] {
    halt;
    op io.out[str]["never printed\n"];
}
