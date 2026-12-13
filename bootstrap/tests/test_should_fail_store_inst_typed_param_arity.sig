// expect-error: 1 error[S008]

use[std.io];

store[reg] {
    const[func[int, int] return[int]][cb] = addr[add];
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[callp(p[reg])] return[int] {
    // Wrong arg count through a store-typed param's func field — E008,
    // matching the local-instance form p.cb[args].
    expr[r] = p.cb[10, 5, 7];
    r
}

declare func[main()] return[void] {
    expr[p] = reg[cb = addr[add]];
    expr[r] = callp[p];
}
