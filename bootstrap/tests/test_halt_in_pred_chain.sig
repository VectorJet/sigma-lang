// test_halt_in_pred_chain.sig — verifies standalone halt; inside an inline predicate arm
// Uses anonymous inline pred (not named chain) to avoid BSS/stack-local storage mismatch.
// Guard x>0 is true (x=5), prints "before halt\n", then halt; exits before "after".
// Expected output: "before halt\n" (exit code 1)
// expect-halt
// expect-out-raw: before halt\n

use[std.io];

declare func[main] {
    expr[x] = 5;

    pred[num][x > 0] -> {
        op io.out[str]["before halt\n"];
        halt;
        op io.out[str]["after halt\n"];
    };
    op io.out[str]["after pred\n"];
}
