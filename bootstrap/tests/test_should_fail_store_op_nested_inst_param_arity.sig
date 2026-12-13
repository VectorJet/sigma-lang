// E008: wrong arg count on a NESTED instance-field call inside a store-op
// body, where the outer store-typed value is the op parameter.
// declare op[callnested(p[reg])] { expr[r] = p.inner.cb[10, 5, 7]; r } —
// p.inner.cb resolves through the per-op instance table (p -> reg) plus the
// level-below field name (inner), and the call gets the same signature
// check as a local instance chain.
// expect-error: 1 error[S008]

use[std.io];
use[reg];

store[inner] {
    func[int, int] return[int] [cb];
}

store[reg] {
    var[inner];

    declare op[callnested(p[reg])] {
        expr[r] = p.inner.cb[10, 5, 7];  // E008: func[int,int] takes 2 args
        r
    };
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[main()] return[void] {
    expr[inn] = inner[cb = addr[add]];
    expr[p] = reg[inner = inn];
    expr[r] = reg.callnested[p];
    op io.out[int][r];
}
