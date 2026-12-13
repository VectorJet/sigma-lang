// Runtime rebind of func-typed store fields through instance chains:
// op set[p.inner.cb] = addr[sub] swaps the handler through the whole
// chain, and op set[inn.cb] = addr[sub] does the same single-level.
// Codegen walks p -> inner -> cb, null-checks, and writes the function
// pointer; the next direct call through the chain dispatches the new
// handler. Semantic gives dot-form writes E011 signature parity with the
// bracket form, so these same-signature rebinds are accepted.
// expect-out-raw: 22\n22\n22\n

use[std.io];

store[inner] {
    func[int, int] return[int] [cb];
    var[tail];
}

store[outer] {
    var[inner];
    var[z];
}

// depth-3 stores: outer2.mid.leaf.cb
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
    // 1. single-level rebind: inn.cb add -> sub; call gives 30 - 8 = 22
    expr[inn] = inner[cb = addr[add], tail = 0];
    op set[inn.cb] = addr[sub];
    expr[r1] = inn.cb[30, 8];
    op io.out[int][r1];  // 22
    op io.out[str]["\n"];

    // 2. nested rebind through the chain: p.inner.cb add -> sub; 30 - 8 = 22
    expr[inn2] = inner[cb = addr[add], tail = 1];
    expr[p] = outer[inner = inn2, z = 99];
    op set[p.inner.cb] = addr[sub];
    expr[r2] = p.inner.cb[30, 8];
    op io.out[int][r2];  // 22
    op io.out[str]["\n"];

    // 3. depth-3 rebind through the chain: p3.mid.leaf.cb add -> sub; 30 - 8 = 22
    expr[l] = leaf[cb = addr[add]];
    expr[m] = mid[leaf = l];
    expr[p3] = outer2[mid = m];
    op set[p3.mid.leaf.cb] = addr[sub];
    expr[r3] = p3.mid.leaf.cb[30, 8];
    op io.out[int][r3];  // 22
    op io.out[str]["\n"];
}
