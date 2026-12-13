// test_store_func_field_two_stores.sig — two stores with func-typed fields
//
// Regression lock for the store BSS loop's register discipline on the FIELD
// path (.bss_store_field_decl, which pushes r12-r15 around func_field_register
// and write_str). Each store declares a func-typed field followed by a plain
// var field. Unlike store consts, func fields are zero-initialized BSS slots
// that must be written before calling — the write must land on the *correct*
// store's slot, and the func_field table must key (store, field) pairs so
// alpha[handler] calls add while beta[handler] calls sub. If r11 (store
// prefix) or the field index regs were clobbered, the second store's labels
// or func registrations would be wrong — wrong output or a nasm
// undefined-symbol error.
// expect-out-raw: 15\n22\n20\n7\n9\n42\n99\n

use[std.io];

store[alpha] {
    func[int, int] return[int] [handler];
    var[tail];
}

store[beta] {
    func[int, int] return[int] [handler];
    var[tail];
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[sub(a, b)] return[int] {
    return a - b;
}

declare func[mul(a, b)] return[int] {
    return a * b;
}

declare func[main()] return[void] {
    // 1. write and call alpha's handler field (add)
    op set[alpha[handler]] = addr[add];
    expr[r1] = alpha[handler][10, 5];
    op io.out[int][r1];  // 15
    op io.out[str]["\n"];

    // 2. write and call beta's handler field (sub) — same field name, different store
    op set[beta[handler]] = addr[sub];
    expr[r2] = beta[handler][30, 8];
    op io.out[int][r2];  // 22
    op io.out[str]["\n"];

    // 3. rebind alpha's handler and call again
    op set[alpha[handler]] = addr[mul];
    expr[r3] = alpha[handler][4, 5];
    op io.out[int][r3];  // 20
    op io.out[str]["\n"];

    // 4. alpha's tail field must resolve to var_alpha_tail
    op set[alpha[tail]] = 7;
    expr[r4] = alpha[tail];
    op io.out[int][r4];  // 7
    op io.out[str]["\n"];

    // 5. beta's tail field must resolve to var_beta_tail
    op set[beta[tail]] = 9;
    expr[r5] = beta[tail];
    op io.out[int][r5];  // 9
    op io.out[str]["\n"];

    // 6. copies of each store's field keep indirect-call semantics
    expr[fa] = alpha[handler];
    expr[fb] = beta[handler];
    expr[r6] = fa[6, 7];
    op io.out[int][r6];  // 42
    op io.out[str]["\n"];
    expr[r7] = fb[100, 1];
    op io.out[int][r7];  // 99
    op io.out[str]["\n"];
}
