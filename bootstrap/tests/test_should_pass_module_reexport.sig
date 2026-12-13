// test_should_pass_module_reexport.sig — `public use[rexp_a]` in rexp_b.sig
// re-exports rexp_a's public members under rexp_b's namespace:
//
//   rexp_b.double[6]  -> rexp_a.double (re-exported func):  12
//   rexp_b.H          -> rexp_a.H     (re-exported const):  21
//   rexp_b.triple[3]  -> rexp_b.triple (own func):           9
//
// Expected output:
//   12
//   21
//   9
// expect-out-raw: 12\n21\n9\n

use[std.io];
use[rexp_b];

declare func[main] {
    expr[r] = rexp_b.double[6];
    eval io.out[int][r];
    eval io.out[str]["\n"];

    expr[h] = rexp_b.H;
    eval io.out[int][h];
    eval io.out[str]["\n"];

    expr[t] = rexp_b.triple[3];
    eval io.out[int][t];
    eval io.out[str]["\n"];
}
