// Function pointers: typed expr bind, indirect call at statement level
// (eval fp[...]) and expression level (fp[...]), then rebind via op set.
// expect-out-raw: 15\n22\n140\n

use[std.io];

declare func[add(a[int], b[int])] return[int] {
    return a + b;
};

declare func[sub(a[int], b[int])] return[int] {
    return a - b;
};

declare func[main()] {
    mut expr[func[int, int] return[int]][fp] = addr[add];

    // indirect statement call (result discarded)
    eval fp[20, 22];

    // indirect expression call
    expr[r] = fp[10, 5];
    op io.out[int][r];
    op io.out[str]["\n"];

    // rebind and call again
    op set[fp] = addr[sub];
    expr[r2] = fp[30, 8];
    op io.out[int][r2];
    op io.out[str]["\n"];

    // add via fp after rebind to sub
    op set[fp] = addr[add];
    expr[r3] = fp[100, 40];
    op io.out[int][r3];
    op io.out[str]["\n"];
};
