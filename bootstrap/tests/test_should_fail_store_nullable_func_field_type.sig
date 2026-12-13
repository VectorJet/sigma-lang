// E007: wrong arg type on a nullable func | null field through a nested
// instance chain. The union's func branch goes through the same signature
// check as a plain func field, so arg-type mismatches are caught too.
// expect-error: 1 error[S007]

use[std.io];

store[inner] {
    func[int, int] return[int] | null [cb];
    var[x];
}

store[outer] {
    var[inner];
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[main()] return[void] {
    expr[inn] = inner[cb = addr[add], x = 5];
    expr[p] = outer[inner = inn];
    expr[r1] = p.inner.cb[10, "x"];  // E007: str arg into int param
    op io.out[int][r1];
}
