// E011: wrong-signature rebind on a NULLABLE func | null field through a
// dot-form write. op set[inn.cb] = addr[add2] resolves cb to the union
// type; the union-with-func write gate compares the value against the func
// branch, so a 1-arg function pointer is rejected — same-signature rebinds
// (sub) stay accepted.
// expect-error: 1 error[S011]

use[std.io];

store[inner] {
    func[int, int] return[int] | null [cb];
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[add2(c)] return[int] {
    return c * 2;
}

declare func[main()] return[void] {
    expr[inn] = inner[cb = addr[add]];
    op set[inn.cb] = addr[add2];  // E011: func[int,int] vs func[any]
    expr[r1] = inn.cb[10, 5];
    op io.out[int][r1];
}
