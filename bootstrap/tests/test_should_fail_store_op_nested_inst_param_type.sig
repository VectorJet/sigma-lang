// E007: wrong argument TYPE on a NESTED instance-field call inside a
// store-op body, where the outer store-typed value is the op parameter.
// declare op[callnested(p[reg])] { expr[r] = p.inner.cb[10, "x"]; r } —
// the string arg must be rejected against the func[int, int] signature,
// pairing with the E008 arity counterpart for full signature parity.
// expect-error: 1 error[S007]

use[std.io];
use[reg];

store[inner] {
    func[int, int] return[int] [cb];
}

store[reg] {
    var[inner];

    declare op[callnested(p[reg])] {
        expr[r] = p.inner.cb[10, "x"];  // E007: arg 2 must be int, got str
        r
    };
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[main()] return[void] {
    expr[inn] = inner[cb = addr[add]];
    expr[p] = reg[inner = inn];
    expr[r] = reg.callnested[p];
    op io.out[int][r];
}
