// test_should_pass_module_cycle.sig — a compile-time import cycle must
// terminate (dedup on namespace, registered before each module's own nested
// scan) and both modules' decls must still resolve. Without the cycle break
// this would recurse until the stack overflows.
//
//   main ──use[sub.cyc_a]──> tests/sub/cyc_a.sig
//                               └──use[cyc_b]──> tests/sub/cyc_b.sig
//                                                    └──use[cyc_a]──> SKIPPED (dedup)
//
// Expected output:
//   1
//   2
// expect-out-raw: 1\n2\n

use[std.io];
use[sub.cyc_a];
use[sub.cyc_b];

declare func[main] {
    expr[a] = cyc_a.A;
    expr[b] = cyc_b.B;
    eval io.out[int][a];
    eval io.out[str]["\n"];
    eval io.out[int][b];
    eval io.out[str]["\n"];
}
