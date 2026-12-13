// test_store_func_const_two_stores.sig — two stores with func consts
//
// Regression lock for the store BSS loop's register discipline: the loop
// keeps r11 = store name_ptr, r13 = fields_ptr, r14 = fields_count,
// r15 = index live across every field handler. Each store here declares a
// func const (which emits .data, switching the section) followed by a plain
// var field (whose BSS slot must still get the *correct* store prefix). If
// r11 or r15 were clobbered by the const emission, the second store's labels
// would be mis-prefixed or the loop would walk the wrong slot — wrong output
// or a nasm undefined-symbol error.
// expect-out-raw: 15\n22\n7\n9\n3\n99\n

use[std.io];

store[alpha] {
    const[func[int, int] return[int]][cb] = addr[add];
    var[tail];
}

store[beta] {
    const[func[int, int] return[int]][cb] = addr[sub];
    var[tail];
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[sub(a, b)] return[int] {
    return a - b;
}

declare func[main()] return[void] {
    // 1. direct call through alpha's func const
    expr[r1] = alpha[cb][10, 5];
    op io.out[int][r1];  // 15
    op io.out[str]["\n"];

    // 2. direct call through beta's func const (same field name, different store)
    expr[r2] = beta[cb][30, 8];
    op io.out[int][r2];  // 22
    op io.out[str]["\n"];

    // 3. write alpha's tail field — must resolve to var_alpha_tail
    op set[alpha[tail]] = 7;
    expr[r3] = alpha[tail];
    op io.out[int][r3];  // 7
    op io.out[str]["\n"];

    // 4. write beta's tail field — must resolve to var_beta_tail
    op set[beta[tail]] = 9;
    expr[r4] = beta[tail];
    op io.out[int][r4];  // 9
    op io.out[str]["\n"];

    // 5. copies of each store's const keep indirect-call semantics
    expr[fa] = alpha[cb];
    expr[fb] = beta[cb];
    expr[r5] = fa[1, 2];
    op io.out[int][r5];  // 3
    op io.out[str]["\n"];
    expr[r6] = fb[100, 1];
    op io.out[int][r6];  // 99
    op io.out[str]["\n"];
}
