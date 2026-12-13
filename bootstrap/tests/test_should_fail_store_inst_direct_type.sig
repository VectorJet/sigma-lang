// test_should_fail_store_inst_direct_type.sig — wrong arg type on a direct
// call through an instance func field (p.cb["hi", 5] into func[int, int])
// must fire E007, matching the store[field][args] call form.
// expect-error: 1 error[S007]

use[std.io];

store[reg] {
    const[func[int, int] return[int]][cb] = addr[add];
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[main()] return[void] {
    expr[p] = reg[cb = addr[add]];
    expr[r] = p.cb["hi", 5];
    op io.out[int][r];
}
