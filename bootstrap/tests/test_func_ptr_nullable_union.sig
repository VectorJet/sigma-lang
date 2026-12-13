// Function pointers in a nullable union type: func[...] | null.
// A non-null pointer bound to the union still calls correctly.
// expect-out-raw: 42\n10\n

use[std.io];

declare func[double(a[int])] return[int] {
    return a * 2;
};

declare func[main()] {
    expr[func[int] return[int] | null][fp] = addr[double];

    // indirect call through the union-typed variable
    expr[r] = fp[21];
    op io.out[int][r];
    op io.out[str]["\n"];

    // rebind to null, then to a real function again
    mut expr[func[int] return[int] | null][g] = addr[double];
    op set[g] = null;
    op set[g] = addr[double];
    expr[r2] = g[5];
    op io.out[int][r2];
    op io.out[str]["\n"];
};
