// test_should_fail_store_op_func_param_arity.sig — wrong arg count on a
// func-typed op parameter call (f[10, 5, 7] into func[int, int]) must fire
// E008 inside the op body, matching the func-param call form.
// expect-error: 1 error[S008]

use[std.io];
use[reg];

store[reg] {
    declare op[apply(f[func[int, int] return[int]])] {
        expr[r] = f[10, 5, 7];
        r
    };
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[main()] return[void] {
    expr[r] = reg.apply[addr[add]];
    op io.out[int][r];
}
