// test_store_func_const_null.sig — calling a null store-scoped func const
//
// A nullable func const in a store body (const[func[..] | null][nc] = null)
// left at null is caught by the same runtime null-pointer check as func-var
// pointers: reg[nc][5] terminates with "Null pointer dereference".
// expect-halt

use[std.io];

store[reg] {
    const[func[int] return[int] | null][nc] = null;
}

declare func[dbl(a)] return[int] {
    return a * 2;
}

declare func[main()] return[void] {
    expr[r5] = reg[nc][5];
    op io.out[int][r5];
}
