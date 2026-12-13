// test_store_op_inst_param.sig — direct calls through func-typed fields of
// store-op parameters
//
// `declare op[callp(p[reg])] { expr[r] = p.cb[10, 5]; r }` — the op body
// receives a store instance parameter and calls the instance's handler
// pointer directly (p.cb[args]). The parser accepts param[type] annotations
// on store-op params; semantic registers store-typed op params in the
// per-op instance table (E008/E007 parity) and codegen resolves p -> reg at
// both BSS time (store_inst_table) and emission time (per-op instance table).
// expect-out-raw: 15\n22\n7\n

use[std.io];
use[reg];

store[reg] {
    const[func[int, int] return[int]][cb] = addr[add];
    const[func[int, int] return[int]][cd] = addr[sub];

    declare op[callp(p[reg])] {
        expr[r] = p.cb[10, 5];
        r
    };

    declare op[callq(p[reg])] {
        expr[r] = p.cd[30, 8];
        r
    };

    declare op[calce(p[reg])] = p.cb[2, 5];
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[sub(a, b)] return[int] {
    return a - b;
}

declare func[main()] return[void] {
    expr[p] = reg[cb = addr[add], cd = addr[sub]];

    // 1. block-body op: direct call through the instance field
    expr[r] = reg.callp[p];
    op io.out[int][r];  // 15
    op io.out[str]["\n"];

    // 2. same instance, different handler via the other op
    expr[s] = reg.callq[p];
    op io.out[int][s];  // 22
    op io.out[str]["\n"];

    // 3. expression-body op with a typed param
    expr[t] = reg.calce[p];
    op io.out[int][t];  // 7
    op io.out[str]["\n"];
}
