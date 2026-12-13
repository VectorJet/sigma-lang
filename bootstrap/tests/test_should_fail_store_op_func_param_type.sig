// test_should_fail_store_op_func_param_type.sig — wrong arg type on a
// func-typed op parameter call (f["hi", 5] into func[int, int]) must fire
// E007 inside the op body, matching the func-param call form.
// expect-error: 1 error[S007]

use[std.io];
use[reg];

store[reg] {
    declare op[apply(f[func[int, int] return[int]])] {
        expr[r] = f["hi", 5];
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
