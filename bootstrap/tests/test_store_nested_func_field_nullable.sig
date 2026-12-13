// Nullable func fields through nested instance chains: p.inner.cb[args]
// where cb is declared `func[...] | null` (KIND_UNION). The E038
// "cannot call a non-function field" check exempts union-typed fields, so
// nullable func fields keep working through both single-level and nested
// instance chains.
// expect-out-raw: 15\n22\n

use[std.io];

store[inner] {
    func[int, int] return[int] | null [cb];
    var[tail];
}

store[outer] {
    var[inner];
    var[z];
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[sub(a, b)] return[int] {
    return a - b;
}

declare func[main()] return[void] {
    // 1. single-level: inn.cb → add(10, 5) = 15
    expr[inn] = inner[cb = addr[add], tail = 0];
    expr[r1] = inn.cb[10, 5];
    op io.out[int][r1];  // 15
    op io.out[str]["\n"];

    // 2. nested: p.inner.cb → sub(30, 8) = 22
    expr[inn2] = inner[cb = addr[sub], tail = 1];
    expr[p] = outer[inner = inn2, z = 99];
    expr[r2] = p.inner.cb[30, 8];
    op io.out[int][r2];  // 22
    op io.out[str]["\n"];
}
