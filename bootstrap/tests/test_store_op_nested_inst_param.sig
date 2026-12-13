// test_store_op_nested_inst_param.sig — nested instance-field direct calls
// where the OUTER store-typed value is a store-op parameter.
//
// `declare op[callnested(p[reg])] { expr[r] = p.inner.cb[10, 5]; r }` — the
// op body receives a `reg` instance param and dispatches through a
// STORE-TYPED FIELD of it: p -> inner -> cb (null-checked chain read plus
// `call rax`). The store-typed op param registers in the per-op instance
// table (p -> reg), and the func field's store is resolved by the
// level-below field name (`inner`), exactly like a local instance — so the
// E008/E007 signature parity and per-op scoping apply. A sibling op
// declaring a same-named plain vec `p` must NOT be misclassified as an
// instance (per-op instance table regression).
//
// Expected output: 15 5 99
// expect-out-raw: 15\n5\n99\n

use[std.io];
use[reg];

store[inner] {
    func[int, int] return[int] [cb];
}

store[reg] {
    var[inner];

    declare op[callnested(p[reg])] {
        expr[r] = p.inner.cb[10, 5];
        r
    };

    // sibling op with a same-named plain vec — p here is a vec, not an
    // instance; p[0] must be a plain vec read, not an indirect call
    declare op[vecread()] {
        vec[int][p] size[4];
        op set[p[0]] = 99;
        expr[r] = p[0];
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
    // 1. nested dispatch through the op param: p.inner.cb -> add(10, 5) = 15
    expr[inn] = inner[cb = addr[add]];
    expr[p] = reg[inner = inn];
    expr[r] = reg.callnested[p];
    op io.out[int][r];  // 15
    op io.out[str]["\n"];

    // 2. a different instance bound to sub dispatches through the same op:
    //    p2.inner.cb -> sub(10, 5) = 5
    expr[inn2] = inner[cb = addr[sub]];
    expr[p2] = reg[inner = inn2];
    expr[s] = reg.callnested[p2];
    op io.out[int][s];  // 5
    op io.out[str]["\n"];

    // 3. sibling op: the same-named plain vec p is NOT an instance
    expr[t] = reg.vecread[];
    op io.out[int][t];  // 99
    op io.out[str]["\n"];
}
