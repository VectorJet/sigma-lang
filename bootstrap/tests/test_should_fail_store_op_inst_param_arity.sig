// test_should_fail_store_op_inst_param_arity.sig — wrong arg count on a
// direct call through an instance field inside a store-op body (p.cb[10, 5, 7])
// must fire E008, matching the func-param / store[field][args] call forms.
// expect-error: 1 error[S008]

use[std.io];
use[reg];

store[reg] {
    const[func[int, int] return[int]][cb] = addr[add];

    declare op[callp(p[reg])] {
        expr[r] = p.cb[10, 5, 7];
        r
    };
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[main()] return[void] {
    expr[p] = reg[cb = addr[add]];
    expr[r] = reg.callp[p];
    op io.out[int][r];
}
