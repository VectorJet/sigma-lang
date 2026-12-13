// E008: wrong arg count on a nullable func | null field through a nested
// instance chain. The union's func branch is signature-checked just like a
// plain func field (E008/E007 parity with the KIND_FUNC path).
// expect-error: 1 error[S008]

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
    expr[r1] = p.inner.cb[10, 5, 7];  // E008: func|null field takes 2 args
    op io.out[int][r1];
}
