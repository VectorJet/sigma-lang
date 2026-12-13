// test_should_pass_module_double_colon.sig — Phase 4 Step 3: `::` is a
// DEPRECATED alias of the unified dot access operator.
//
// Phase 4 unified ALL access on '.' (math.abs, io.out, malloc.heap_start,
// p.x). `::` still works but emits warning[W004]; the final semantics are
// decided during bootstrap. This fixture keeps `::` end-to-end coverage
// (module funcs, consts, and the math::mathbox::op chain emit the same
// mangled labels as the dotted form: math_abs, var_math_PI, mathbox_op).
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
    // Module func call in expression position (:: form)
    expr[r1] = math::abs[-5];
    eval io.out[int][r1];
    eval io.out[str]["\n"];

    // Module func call via eval's ns::name form (emits call math_abs)
    eval math::abs[-10];

    // Module const read via :: (var_math_PI)
    expr[p] = math::PI;
    eval io.out[int][p];
    eval io.out[str]["\n"];

    // Sibling module func via :: (calls abs by plain name internally)
    expr[r2] = math::clamp_abs[-7, 0, 3];
    eval io.out[int][r2];
    eval io.out[str]["\n"];

    // Module store ops via the :: chain math::mathbox::op[args]
    expr[v] = math::mathbox::init[5];
    expr[w] = math::mathbox::add[3];
    expr[t] = math::mathbox::total[];
    eval io.out[int][t];
    eval io.out[str]["\n"];
}
