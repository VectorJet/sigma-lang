// test_body_const.sig — function-body consts initialize their slots
//
// Previously a const declared inside a function body allocated a zeroed BSS
// slot with no runtime init, so reading it gave 0 and a func-typed body const
// was always null at call time. Now gen_block evaluates each body const at its
// declaration point and stores the value (store-prefixed inside store ops).
// expect-out-raw: 42\n15\n11\n107\n

use[std.io];

declare func[add(a, b)] return[int] {
    return a + b;
}

store[calc] {
    declare op[combine()] {
        const[int][bs] = 100;
        const[func[int, int] return[int]][cb] = addr[add];
        expr[r] = bs + cb[3, 4];
        op io.out[int][r];
        op io.out[str]["\n"];
    };
}

declare func[main()] return[void] {
    // int const initializes its slot at the declaration point
    const[int][c] = 42;
    expr[r1] = c;
    op io.out[int][r1];
    op io.out[str]["\n"];

    // func-typed body const: initialized pointer, indirect call works
    const[func[int, int] return[int]][fcp] = addr[add];
    expr[r2] = fcp[10, 5];
    op io.out[int][r2];
    op io.out[str]["\n"];

    // a const initializer may reference a previously declared local
    const[int][x] = 5;
    const[int][y] = x + 6;
    expr[r3] = y;
    op io.out[int][r3];
    op io.out[str]["\n"];

    // store-op body consts (store-prefixed slots) initialize too
    eval calc.combine[];
}
