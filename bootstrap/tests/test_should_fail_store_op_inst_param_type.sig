// test_should_fail_store_op_inst_param_type.sig — wrong arg type on a
// direct call through an instance field inside a store-op body
// (p.cb["hi", 5] into func[int, int]) must fire E007.
// expect-error: 1 error[S007]

use[std.io];
use[reg];

store[reg] {
    const[func[int, int] return[int]][cb] = addr[add];

    declare op[callp(p[reg])] {
        expr[r] = p.cb["hi", 5];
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
