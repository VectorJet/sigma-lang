// A null function pointer called at runtime hits the null-pointer check:
// the program must terminate with "Null pointer dereference".
// expect-halt

use[std.io];

declare func[add(a[int], b[int])] return[int] {
    return a + b;
};

declare func[main()] {
    expr[func[int, int] return[int] | null][fp] = null;

    // indirect call through a null pointer -> runtime null check
    expr[r] = fp[1, 2];
    op io.out[int][r];
};
