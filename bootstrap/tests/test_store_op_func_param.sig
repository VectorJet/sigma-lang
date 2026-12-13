// test_store_op_func_param.sig — func-typed store-op parameters
//
// `declare op[apply(f[func[int, int] return[int]])] { expr[r] = f[10, 5]; r }`
// — a store op can take a function-pointer parameter and call it indirectly
// (f[args]). The parser accepts param[type] annotations on store-op params;
// codegen's BSS pass registers func-typed op params in func_var_table under
// the store's scope (so f[args] classifies as an indirect call inside the op
// body, not array indexing), and the emission pass spills the param to a
// plain-name local slot. Union-of-func params (f[func[..] | null]) work too.
// expect-out-raw: 15\n22\n7\n

use[std.io];
use[reg];

store[reg] {
    declare op[apply(f[func[int, int] return[int]])] {
        expr[r] = f[10, 5];
        r
    };

    declare op[applyu(f[func[int, int] return[int] | null])] {
        expr[r] = f[30, 8];
        r
    };

    declare op[applee(f[func[int, int] return[int]])] = f[2, 5];
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[sub(a, b)] return[int] {
    return a - b;
}

declare func[main()] return[void] {
    // 1. block-body op with a func-typed param
    expr[r] = reg.apply[addr[add]];
    op io.out[int][r];  // 15
    op io.out[str]["\n"];

    // 2. different handler, union-typed param
    expr[s] = reg.applyu[addr[sub]];
    op io.out[int][s];  // 22
    op io.out[str]["\n"];

    // 3. expression-body op with a func-typed param
    expr[t] = reg.applee[addr[add]];
    op io.out[int][t];  // 7
    op io.out[str]["\n"];
}
