// Nested instance-field direct calls: p.inner.cb[args]
//
// A store-typed field (inner) holds a pointer to another store instance whose
// func-typed field (cb) can be called directly through the whole chain —
// without copying the pointer into a local func var first. Semantic resolves
// the func field's store by the level-below field name (the walk_member_chain
// name convention), signature-checks the args (E008/E007), and codegen routes
// the whole dot chain through walk_member_chain so the emitted code reads
// p → inner → cb and does a null-checked `call rax`.
// expect-out-raw: 15\n22\n35\n150\n

use[std.io];

store[inner] {
    func[int, int] return[int] [cb];
    var[tail];
}

store[outer] {
    var[inner];
    var[z];
}

// deep-chain stores: outer2.mid.leaf.cb
store[leaf] {
    func[int, int] return[int] [cb];
}

store[mid] {
    var[leaf];
}

store[outer2] {
    var[mid];
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[sub(a, b)] return[int] {
    return a - b;
}

declare func[main()] return[void] {
    // 1. single-level nesting: p.inner.cb → add(10, 5) = 15
    expr[inn] = inner[cb = addr[add], tail = 0];
    expr[p] = outer[inner = inn, z = 99];
    expr[r1] = p.inner.cb[10, 5];
    op io.out[int][r1];  // 15
    op io.out[str]["\n"];

    // 2. swap in a different inner instance (sub) and call through the chain
    expr[inn2] = inner[cb = addr[sub], tail = 1];
    expr[p2] = outer[inner = inn2, z = 7];
    expr[r2] = p2.inner.cb[30, 8];
    op io.out[int][r2];  // 22
    op io.out[str]["\n"];

    // 3. three-level chain: p3.mid.leaf.cb → sub(40, 5) = 35
    expr[l] = leaf[cb = addr[sub]];
    expr[m] = mid[leaf = l];
    expr[p3] = outer2[mid = m];
    expr[r3] = p3.mid.leaf.cb[40, 5];
    op io.out[int][r3];  // 35
    op io.out[str]["\n"];

    // 4. the first instance var still resolves add(100, 50) = 150
    expr[r4] = p.inner.cb[100, 50];
    op io.out[int][r4];  // 150
    op io.out[str]["\n"];
}
