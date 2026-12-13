// test_should_pass_module_private.sig — public module members are reachable
// qualified from the importer; the module's PRIVATE members are used
// internally (plain name) by its public func, which must still work.
//
//   mpriv.shown[4] -> hidden[4]*2? no: hidden[4] = 8, + SECRET(99) = 107
//   mpriv.PUB                                    = 314
//
// Expected output:
//   107
//   314
// expect-out-raw: 107\n314\n

use[std.io];
use[mpriv];

declare func[main] {
    expr[r] = mpriv.shown[4];
    eval io.out[int][r];
    eval io.out[str]["\n"];

    expr[p] = mpriv.PUB;
    eval io.out[int][p];
    eval io.out[str]["\n"];
}
