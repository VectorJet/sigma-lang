// E011: wrong-signature rebind through a NESTED dot-form func-field write.
// op set[p.inner.cb] = addr[add2] resolves cb's store as "inner" through
// the chain and must reject the mismatched 1-arg function pointer.
// expect-error: 1 error[S011]

use[std.io];

store[inner] {
    func[int, int] return[int] [cb];
}

store[outer] {
    var[inner];
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[add2(c)] return[int] {
    return c * 2;
}

declare func[main()] return[void] {
    expr[inn] = inner[cb = addr[add]];
    expr[p] = outer[inner = inn];
    op set[p.inner.cb] = addr[add2];  // E011: func[int,int] vs func[any]
    expr[r1] = p.inner.cb[10, 5];
    op io.out[int][r1];
}
