// expect-error: 1 error[C027]

use[std.io];

store[reg] {
    const[func[int, int] return[int]][cb] = addr[add];
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[main()] return[void] {
    // p is a store instance here — p.cb[args] resolves to the func field.
    expr[p] = reg[cb = addr[add]];
    expr[r] = p.cb[10, 5];
    op io.out[int][r];  // 15
    op io.out[str]["\n"];
}

declare func[other()] return[void] {
    // p is a plain vec in THIS function — the emission-time store_inst_table
    // is per-function scoped, so p.cb[1, 2] must NOT resolve as a func-field
    // direct call (E027 array-index error), even though main bound p -> reg.
    vec[int][p] size[4];
    op set[p[0]] = 9;
    expr[r2] = p[0];
    expr[r3] = p.cb[1, 2];
}
