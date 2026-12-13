// test_should_pass_use_three_deep.sig — Phase 4 Step 4: 3-component
// namespace paths.
//
//   main ──use[aa.bb.cc]──> tests/aa/bb/cc.sig  (importer-relative)
//
// The namespace is the LAST component ("cc"), so qualified access uses
// cc.double[...] (module func) and cc.VALUE (module const).
//
// Expected output:
//   6
//   21
// expect-out-raw: 6\n21\n

use[std.io];
use[aa.bb.cc];

declare func[main] {
    // Module func via 3-deep import
    expr[r] = cc.double[3];
    eval io.out[int][r];
    eval io.out[str]["\n"];

    // Module const via 3-deep import
    expr[v] = cc.VALUE;
    eval io.out[int][v];
    eval io.out[str]["\n"];
}
