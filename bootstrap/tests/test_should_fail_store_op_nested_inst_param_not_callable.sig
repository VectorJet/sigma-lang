// E038: invoking a NON-FUNCTION field through a nested instance chain
// inside a store-op body, where the outer store-typed value is the op
// parameter. declare op[callx(p[reg])] { expr[r] = p.inner.x[10, 5]; r } —
// p resolves via the per-op instance table (p -> reg), inner is a
// store-typed field, and x is an int slot: the call form on a non-func
// field must report E038 ("cannot call a non-function field", naming the
// type) — the op-param analogue of the local-instance nested E038 test —
// not fall through to the array-indexing E027.
// expect-error: 1 error[S038]

use[std.io];
use[reg];

store[inner] {
    var[x];
}

store[reg] {
    var[inner];

    declare op[callx(p[reg])] {
        expr[r] = p.inner.x[10, 5];  // E038: x is int, not callable
        r
    };
}

declare func[main()] return[void] {
    expr[inn] = inner[x = 5];
    expr[p] = reg[inner = inn];
    expr[r] = reg.callx[p];
}
