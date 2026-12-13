// test_store_inst_func_const.sig — func-typed store consts in store instances
//
// A store-body const (const[func[..] return[..]][cb] = addr[add]) can be used
// as a store-instance field initializer: reg[cb = addr[add]] stores the func
// pointer in the instance slot, and the dot access p.cb reads it back so a
// typed or untyped local copy becomes a callable indirect-call target. The
// dot-field offset walker counts const fields, so p.cb resolves to the
// instance's slot even when a plain var field follows it.
// expect-out-raw: 15\n22\n20\n6\n0\n42\n9\n

use[std.io];

store[reg] {
    const[func[int, int] return[int]][cb] = addr[add];
    const[func[int] return[int] | null][nc] = null;
    var[tail];
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[sub(a, b)] return[int] {
    return a - b;
}

declare func[mul(a, b)] return[int] {
    return a * b;
}

declare func[dbl(a)] return[int] {
    return a * 2;
}

declare func[main()] return[void] {
    // instance whose func-const slot is overridden per instance. Instance
    // initializers list data fields in declaration order (cb, nc, tail), so
    // dot offsets line up with the store's field layout.
    expr[p1] = reg[cb = addr[add], nc = null, tail = 1];
    expr[p2] = reg[cb = addr[sub], nc = null, tail = 2];
    expr[p3] = reg[cb = addr[mul], nc = null, tail = 3];

    // 1. typed func-var copy from the instance field, then indirect call
    expr[func[int, int] return[int]][f1] = p1.cb;
    expr[r1] = f1[10, 5];
    op io.out[int][r1];  // 15
    op io.out[str]["\n"];

    // 2. untyped copy also registers as an indirect-call target
    expr[f2] = p2.cb;
    expr[r2] = f2[30, 8];
    op io.out[int][r2];  // 22
    op io.out[str]["\n"];

    // 3. non-null dispatch per instance (mul)
    expr[f3] = p3.cb;
    expr[r3] = f3[4, 5];
    op io.out[int][r3];  // 20
    op io.out[str]["\n"];

    // 4. plain fields following the const stay readable via dot access
    expr[t1] = p1.tail;
    expr[t2] = p2.tail;
    expr[t3] = p3.tail;
    expr[t] = t1 + t2 + t3;
    op io.out[int][t];  // 6
    op io.out[str]["\n"];

    // 5. nullable func const in an instance: null slot reads 0, non-null
    //    slot copies to a local and calls through it
    expr[pn] = reg[cb = addr[add], nc = null, tail = 4];
    expr[zn] = pn.nc;
    op io.out[int][zn];  // 0
    op io.out[str]["\n"];
    expr[qn] = reg[cb = addr[add], nc = addr[dbl], tail = 5];
    expr[fn] = qn.nc;
    expr[rn] = fn[21];
    op io.out[int][rn];  // 42
    op io.out[str]["\n"];
    expr[tn] = pn.tail + qn.tail;
    op io.out[int][tn];  // 9
    op io.out[str]["\n"];
}

