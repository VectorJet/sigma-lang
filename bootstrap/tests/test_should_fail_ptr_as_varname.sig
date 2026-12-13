// Should fail: 'ptr' is now a reserved keyword (TT_PTR_KW)
// Using it as a variable name in expr[ptr] must trigger E036
// expect-error: 1 error[P036]

use[std.io];

declare func[main] return[void] {
    expr[ptr] = 1;
    op io.out[int][ptr];
}
