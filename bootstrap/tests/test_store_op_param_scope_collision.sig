// test_store_op_param_scope_collision.sig — per-op scoping of func-typed op
// params. Op `apply` takes a func-typed param `f`; sibling op `vecread`
// declares a PLAIN vec `f`. Before per-op scoping, `f` was registered under
// the STORE scope, so `f[0]` in vecread matched the func var and was emitted
// as an indirect call (segfault). Now op params/locals scope to the op name.
//
// Expected output: 15 99 22
// expect-out-raw: 15\n99\n22\n

use[std.io];
use[reg];

store[reg] {
    const[func[int, int] return[int]][cb] = addr[add];

    declare op[apply(f[func[int, int] return[int]])] {
        expr[r] = f[10, 5];
        r
    };

    declare op[vecread()] {
        vec[int][f] size[4];
        op set[f[0]] = 99;
        expr[r] = f[0];
        r
    };

    declare op[use_cd()] {
        const[func[int, int] return[int]][cd] = addr[sub];
        expr[r] = cd[30, 8];
        r
    };
}

declare func[add(a, b)] return[int] { return a + b; }
declare func[sub(a, b)] return[int] { return a - b; }

declare func[main()] return[void] {
    expr[r] = reg.apply[addr[add]];
    op io.out[int][r];   // 15 — indirect call through op param f
    op io.out[str]["\n"];

    expr[s] = reg.vecread[];
    op io.out[int][s];   // 99 — plain vec read, NOT an indirect call
    op io.out[str]["\n"];

    expr[t] = reg.use_cd[];
    op io.out[int][t];   // 22 — per-op const scope
    op io.out[str]["\n"];
}
