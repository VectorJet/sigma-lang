// E008: wrong arg count on a nullable func | null field called directly.
// Nullable func fields resolve to KIND_UNION — the call is routed through
// the same signature check as a plain func field, so arity errors are
// caught precisely (not silently ignoring the extra argument).
// expect-error: 1 error[S008]

use[std.io];

store[inner] {
    func[int, int] return[int] | null [cb];
    var[x];
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[main()] return[void] {
    expr[inn] = inner[cb = addr[add], x = 5];
    expr[r1] = inn.cb[10, 5, 7];  // E008: func|null field takes 2 args
    op io.out[int][r1];
}
