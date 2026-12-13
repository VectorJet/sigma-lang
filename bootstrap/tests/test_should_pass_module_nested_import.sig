// test_should_pass_module_nested_import.sig — a module may import other
// modules (nested use[...]), resolved relative to the module's own file.
//
//   main ──use[sub.deep]──> tests/sub/deep.sig
//                              └──use[helper]──> tests/sub/helper.sig
//
// deep.quad[10] internally calls helper.double[10] = 20, then returns 40.
//
// Expected output:
//   40
//   7
//   314
use[std.io];
use[math];
use[sub.deep];

declare func[main] {
    // Nested import: deep.quad calls helper.double internally.
    expr[q] = deep.quad[10];
    eval io.out[int][q];
    eval io.out[str]["\n"];

    // Const from the nested module.
    expr[g] = deep.G;
    eval io.out[int][g];
    eval io.out[str]["\n"];

    // A sibling module still works alongside the nested chain.
    expr[p] = math.PI;
    eval io.out[int][p];
    eval io.out[str]["\n"];
}
