// Higher-order function pointers: pass a function pointer as an argument,
// both through a pre-bound variable and inline as addr[func].
// expect-out-raw: 42\n7\n7\n

use[std.io];

declare func[add(a[int], b[int])] return[int] {
    return a + b;
};

declare func[mul(a[int], b[int])] return[int] {
    return a * b;
};

declare func[apply(f[func[int, int] return[int]], x[int], y[int])] return[int] {
    return f[x, y];
};

declare func[main()] {
    mut expr[func[int, int] return[int]][fp] = addr[mul];

    // pass pre-bound fp
    expr[r1] = apply[fp, 6, 7];
    op io.out[int][r1];
    op io.out[str]["\n"];

    // pass addr[func] inline
    expr[r2] = apply[addr[add], 3, 4];
    op io.out[int][r2];
    op io.out[str]["\n"];

    // func-typed param chained through a second higher-order helper
    expr[r3] = apply[addr[add], apply[fp, 2, 3], 1];
    op io.out[int][r3];
    op io.out[str]["\n"];
};
