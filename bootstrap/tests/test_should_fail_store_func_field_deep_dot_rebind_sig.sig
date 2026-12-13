// E011: wrong-signature rebind through a THREE-level dot-form chain.
// op set[p.mid.leaf.cb] = addr[add2] must resolve cb's store as "leaf"
// (the field name of the outermost node's base, p.mid.leaf) — NOT the
// deepest-walked node p.mid. The depth-3 store resolution regression guard:
// a wrong 1-arg function pointer must be rejected like at depths 1-2.
// expect-error: 1 error[S011]

use[std.io];

store[leaf] {
    func[int, int] return[int] [cb];
}

store[mid] {
    var[leaf];
}

store[outer] {
    var[mid];
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[add2(c)] return[int] {
    return c * 2;
}

declare func[main()] return[void] {
    expr[l] = leaf[cb = addr[add]];
    expr[m] = mid[leaf = l];
    expr[p] = outer[mid = m];
    op set[p.mid.leaf.cb] = addr[add2];  // E011: func[int,int] vs func[any]
    expr[r1] = p.mid.leaf.cb[10, 5];
    op io.out[int][r1];
}
