// E011: wrong-signature NESTED func-field rebind through a store-op
// parameter. op set[p.inner.cb] = addr[add2] inside an op with a p[reg]
// param resolves cb's store as "inner" via the per-op instance table and
// must reject the mismatched 1-arg function pointer — the nested analogue
// of test_should_fail_store_op_func_field_dot_rebind_sig.sig (single-level
// p.cb) and the op-param analogue of the local-instance nested rebind.
// expect-error: 1 error[S011]

use[std.io];
use[reg];

store[inner] {
    func[int, int] return[int] [cb];
}

store[reg] {
    var[inner];

    declare op[rebind(p[reg])] {
        op set[p.inner.cb] = addr[add2];  // E011: func[int,int] vs func[any]
    };
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[add2(c)] return[int] {
    return c * 2;
}

declare func[main()] return[void] {
    expr[inn] = inner[cb = addr[add]];
    expr[p] = reg[inner = inn];
    eval reg.rebind[p];
}
