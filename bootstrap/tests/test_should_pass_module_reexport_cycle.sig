// test_should_pass_module_reexport_cycle.sig — a re-export cycle must
// terminate and still resolve members through it:
//
//   rcyc_a.A  -> own const:  1
//   rcyc_a.B  -> rcyc_a re-exports rcyc_b, B lives there: 2
//
// Expected output:
//   1
//   2
// expect-out-raw: 1\n2\n

use[std.io];
use[rcyc_a];

declare func[main] {
    expr[a] = rcyc_a.A;
    eval io.out[int][a];
    eval io.out[str]["\n"];

    expr[b] = rcyc_a.B;
    eval io.out[int][b];
    eval io.out[str]["\n"];
}
