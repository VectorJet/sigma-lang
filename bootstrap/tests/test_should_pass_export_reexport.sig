// test_should_pass_export_reexport.sig — `export use[exp_leaf]` in
// exp_lib.sig re-exports exp_leaf's public members under exp_lib's
// namespace (flattening a deeper tree to one level):
//
//   exp_lib.double[6]  -> exp_leaf.double (re-exported func):  12
//   exp_lib.H          -> exp_leaf.H     (re-exported const):  21
//   exp_lib.triple[3]  -> exp_lib.triple (own func):           9
//
// Expected output:
//   12
//   21
//   9
// expect-out-raw: 12\n21\n9\n

use[std.io];
use[exp_lib];

declare func[main] {
    // Re-exported func through the flattening module
    expr[r] = exp_lib.double[6];
    eval io.out[int][r];
    eval io.out[str]["\n"];

    // Re-exported const through the flattening module
    expr[h] = exp_lib.H;
    eval io.out[int][h];
    eval io.out[str]["\n"];

    // The flattening module's own member
    expr[t] = exp_lib.triple[3];
    eval io.out[int][t];
    eval io.out[str]["\n"];
}
