// E011: wrong-signature rebind through a dot-form func-field write.
// op set[inn.cb] = addr[add2] targets a func[int, int] return[int] field
// with a 1-arg func — semantic must reject it exactly like the bracket
// form store[cb] = addr[add2] does (no silent acceptance).
// expect-error: 1 error[S011]

use[std.io];

store[inner] {
    func[int, int] return[int] [cb];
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
