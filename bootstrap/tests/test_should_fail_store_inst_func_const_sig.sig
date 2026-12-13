// test_should_fail_store_inst_func_const_sig.sig — E011 on signature mismatch
//
// A store-instance initializer for a func-typed store const is type-checked
// against the const's declared signature: reg[cb = addr[one]] where cb is
// func[int, int] return[int] and one is func[int] return[int] must be
// rejected with E011 (same check as store-field writes in op bodies).
// expect-error: 1 error[S011]

use[std.io];

store[reg] {
    const[func[int, int] return[int]][cb] = addr[add];
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[one(a)] return[int] {
    return a;
}

declare func[main()] return[void] {
    expr[p] = reg[cb = addr[add]];
    // wrong signature: one takes a single int
    expr[q] = reg[cb = addr[one]];
}
