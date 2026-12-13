// test_store_func_const.sig — func-typed consts in store bodies
//
// store[reg] { const[func[int, int] return[int]][cb] = addr[add]; } declares
// a store-scoped immutable func pointer. store[cb][args] calls it directly in
// expression position; plain consts (int) are readable; copies to locals keep
// working as indirect-call targets; nullable func consts (| null) call with
// the same runtime null check as func-var pointers. Writing a store const via
// op set is rejected (E009, covered by test_should_fail_store_func_const_write).
// expect-out-raw: 42\n100\n140\n42\n

use[std.io];

store[reg] {
    const[func[int, int] return[int]][cb] = addr[add];
    const[int][scale] = 100;
    const[func[int] return[int] | null][nc] = addr[dbl];
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[dbl(a)] return[int] {
    return a * 2;
}

declare func[main()] return[void] {
    // 1. direct call through the store-scoped func const
    expr[r1] = reg[cb][20, 22];
    op io.out[int][r1];  // 42
    op io.out[str]["\n"];

    // 2. plain int const read
    expr[r2] = reg[scale];
    op io.out[int][r2];  // 100
    op io.out[str]["\n"];

    // 3. copy the const to a local and call through the local
    expr[fp] = reg[cb];
    expr[r3] = fp[100, 40];
    op io.out[int][r3];  // 140
    op io.out[str]["\n"];

    // 4. nullable func const — non-null path
    expr[r4] = reg[nc][21];
    op io.out[int][r4];  // 42
    op io.out[str]["\n"];
}
