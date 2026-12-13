// Indirect calls are type-checked like direct calls: arg count must match
// the func signature (E008).
// expect-error: 1 error[S008]

use[std.io];

declare func[add(a[int], b[int])] return[int] {
    return a + b;
};

declare func[main()] {
    mut expr[func[int, int] return[int]][fp] = addr[add];
    expr[r] = fp[1];
    op io.out[int][r];
};
