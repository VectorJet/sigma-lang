// test_store_op_nested_inst_param_rebind.sig — NESTED func-field WRITE
// through a store-op parameter.
//
// `declare op[rebind(p[reg])] { op set[p.inner.cb] = addr[sub]; }` — the op
// body receives a `reg` instance param and rebinds the handler of a
// STORE-TYPED FIELD of it: p -> inner -> cb, null-checked chain write of the
// new function pointer. The store-typed op param registers in the per-op
// instance table (p -> reg) and the func field's store resolves by the
// level-below field name (`inner`) — exactly like the local-instance nested
// rebind — so the E011 signature gate applies to the op body too.
//
// Expected output: 38 22 38
// expect-out-raw: 38\n22\n38\n

use[std.io];
use[reg];

store[inner] {
    func[int, int] return[int] [cb];
}

store[reg] {
    var[inner];

    declare op[rebind(p[reg])] {
        op set[p.inner.cb] = addr[sub];
    };

    declare op[callit(p[reg])] {
        expr[r] = p.inner.cb[30, 8];
        r
    };
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[sub(a, b)] return[int] {
    return a - b;
}

declare func[main()] return[void] {
    expr[inn] = inner[cb = addr[add]];
    expr[p] = reg[inner = inn];

    // 1. before the rebind: p.inner.cb dispatches add(30, 8) = 38
    expr[r1] = reg.callit[p];
    op io.out[int][r1];  // 38
    op io.out[str]["\n"];

    // 2. rebind the handler through the chain inside the op body
    eval reg.rebind[p];

    // 3. after: p.inner.cb dispatches sub(30, 8) = 22
    expr[r2] = reg.callit[p];
    op io.out[int][r2];  // 22
    op io.out[str]["\n"];

    // 4. per-instance isolation: a second instance p2 (still bound to add)
    //    is unaffected by the rebind through p — the chain write mutates
    //    only the passed instance
    expr[inn2] = inner[cb = addr[add]];
    expr[p2] = reg[inner = inn2];
    expr[r3] = reg.callit[p2];
    op io.out[int][r3];  // 38
    op io.out[str]["\n"];
}
