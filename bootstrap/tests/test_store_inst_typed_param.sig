// expect-out-raw: 15\n22\n

use[std.io];

store[reg] {
    const[func[int, int] return[int]][cb] = addr[add];
    const[func[int, int] return[int]][cd] = addr[sub];
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[sub(a, b)] return[int] {
    return a - b;
}

// A store-typed param can be called directly through its func field — the
// param registers in the per-function instance table (semantic + codegen),
// so p.cb[args] dispatches and is signature-checked like a local instance.
declare func[callp(p[reg], which[int])] return[int] {
    if[which == 1] {
        expr[r] = p.cb[10, 5];
        r
    } else {
        expr[r] = p.cd[30, 8];
        r
    }
}

declare func[main()] return[void] {
    expr[p] = reg[cb = addr[add], cd = addr[sub]];
    expr[a] = callp[p, 1];
    op io.out[int][a];  // 15
    op io.out[str]["\n"];
    expr[b] = callp[p, 0];
    op io.out[int][b];  // 22
    op io.out[str]["\n"];
}
