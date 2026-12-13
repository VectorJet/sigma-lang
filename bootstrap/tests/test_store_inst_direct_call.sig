// test_store_inst_direct_call.sig — direct calls through instance fields
//
// `expr[p] = reg[cb = addr[add]]` then `p.cb[10, 5]` calls the instance's
// handler pointer WITHOUT an intermediate local copy (the copy form is
// `expr[fp] = p.cb; fp[args]`). The codegen's .gem_dot_inst_check resolves
// p -> store via the per-function emission-time store-instance table,
// verifies the field is func-typed via func_field_lookup, and routes to the
// indirect-call path (slot read -> null check -> call rax). Semantic
// signature-checks the args (E008/E007 parity with store[field][args]).
// expect-out-raw: 15\n22\n20\n44\n42\n4\n99\n15\n

use[std.io];

store[reg] {
    const[func[int, int] return[int]][cb] = addr[add];
    var[tail];
    declare op[twice(x)] {
        expr[r] = x * 2;
        r
    };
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

declare func[main()] return[void] {
    // three instances, each with a different handler
    expr[p1] = reg[cb = addr[add], tail = 1];
    expr[p2] = reg[cb = addr[sub], tail = 2];
    expr[p3] = reg[cb = addr[mul], tail = 3];

    // 1. direct calls through instance fields — no local copy
    expr[a] = p1.cb[10, 5];
    op io.out[int][a];  // 15
    op io.out[str]["\n"];

    expr[b] = p2.cb[30, 8];
    op io.out[int][b];  // 22
    op io.out[str]["\n"];

    expr[c] = p3.cb[4, 5];
    op io.out[int][c];  // 20
    op io.out[str]["\n"];

    // 2. direct call nested inside a larger expression
    expr[d] = p1.cb[2, 3] + p2.cb[40, 1];
    op io.out[int][d];  // 5 + 39 = 44
    op io.out[str]["\n"];

    // 3. store op dispatch still works (dot-form base is a store name, not
    //    an instance — the instance check must not swallow store ops)
    expr[e] = reg.twice[21];
    op io.out[int][e];  // 42
    op io.out[str]["\n"];

    // 4. tail fields still readable via dot access on the same instances
    expr[f] = p1.tail + p3.tail;
    op io.out[int][f];  // 1 + 3 = 4
    op io.out[str]["\n"];

    // 5. mixing direct calls with copies keeps both semantics
    expr[g] = p2.cb;
    expr[h] = g[100, 1];
    op io.out[int][h];  // 99
    op io.out[str]["\n"];
    expr[i] = p1.cb[7, 8];
    op io.out[int][i];  // 15
    op io.out[str]["\n"];
}
