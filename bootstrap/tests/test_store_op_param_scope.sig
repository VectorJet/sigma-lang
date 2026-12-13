// test_store_op_param_scope.sig — per-op scoping of typed op params
//
// The store-op BSS/emission passes scope func-typed op params and instance
// binds to the owning op (and store), so a same-named plain var in another
// function or another op is NOT misclassified as an indirect call or an
// instance. Here `f` is a func-typed param of op apply and a plain vec in
// main; `p` is a store-typed param of op callp and a plain vec in main.
// expect-out-raw: 15\n15\n

use[std.io];
use[reg];

store[reg] {
    const[func[int, int] return[int]][cb] = addr[add];

    declare op[apply(f[func[int, int] return[int]])] {
        expr[r] = f[10, 5];
        r
    };

    declare op[callp(p[reg])] {
        expr[r] = p.cb[10, 5];
        r
    };
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[main()] return[void] {
    vec[int][f] size[4];   // same-named plain vec in main
    vec[int][p] size[4];   // same-named plain vec in main

    expr[r] = reg.apply[addr[add]];
    op io.out[int][r];  // 15 — f resolves as the op's func-typed param
    op io.out[str]["\n"];

    expr[s] = reg.callp[reg[cb = addr[add]]];
    op io.out[int][s];  // 15 — p resolves as the op's store-typed param
    op io.out[str]["\n"];
}
