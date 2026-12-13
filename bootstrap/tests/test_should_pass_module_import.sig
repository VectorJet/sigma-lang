// test_should_pass_module_import.sig — Phase 2: file = module.
//
// use[math] imports tests/math.sig (resolved relative to the importing
// file's directory), splicing its decls under the module namespace "math".
// Members are reached qualified, exactly like the design doc:
//   eval math.abs[-5]     — module func call (ns.name eval form)
//   expr[r] = math.abs[]  — module func call (expression form)
//   expr[p] = math.PI     — module const read
//   math.mathbox.op[..]   — module store op via a qualified chain
//   module func calling a sibling func by plain name (module-internal ref)
//
// Expected output:
//   5
//   314
//   3
//   8
// expect-out-raw: 5\n314\n3\n8\n

use[std.io];
use[math];

declare func[main] {
    // Module func call in expression position (chained member access)
    expr[r1] = math.abs[-5];
    eval io.out[int][r1];
    eval io.out[str]["\n"];

    // Module func call via eval's ns.name form (emits call math_abs)
    eval math.abs[-10];

    // Module const read in expression position
    expr[p] = math.PI;
    eval io.out[int][p];
    eval io.out[str]["\n"];

    // Module func that internally calls a sibling module func by plain name
    expr[r2] = math.clamp_abs[-7, 0, 3];
    eval io.out[int][r2];
    eval io.out[str]["\n"];

    // Module store ops via the qualified chain math.store.op[args]
    expr[v] = math.mathbox.init[5];
    expr[w] = math.mathbox.add[3];
    expr[t] = math.mathbox.total[];
    eval io.out[int][t];
    eval io.out[str]["\n"];
}
