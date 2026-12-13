// Indirect calls are type-checked like direct calls: arg types must match
// the func signature (E007).
// expect-error: 1 error[S007]

use[std.io];

declare func[add(a[int], b[int])] return[int] {
    return a + b;
};

declare func[main()] {
    mut expr[func[int, int] return[int]][fp] = addr[add];
    expr[r] = fp[1, "x"];
    op io.out[int][r];
};
