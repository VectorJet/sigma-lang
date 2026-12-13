// test_should_fail_store_inst_direct_arity.sig — wrong arg count on a
// direct call through an instance func field (p.cb[10, 5, 7]) must fire
// E008, matching the store[field][args] call form.
// expect-error: 1 error[S008]

use[std.io];

store[reg] {
    const[func[int, int] return[int]][cb] = addr[add];
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[main()] return[void] {
    expr[p] = reg[cb = addr[add]];
    expr[r] = p.cb[10, 5, 7];
    op io.out[int][r];
}
