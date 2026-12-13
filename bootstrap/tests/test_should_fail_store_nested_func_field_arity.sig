// E008: arg-count mismatch on a nested instance-field direct call
// expect-error: 1 error[S008]

use[std.io];

store[inner] {
    func[int, int] return[int] [cb];
    var[tail];
}

store[outer] {
    var[inner];
    var[z];
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[main()] return[void] {
    expr[inn] = inner[cb = addr[add], tail = 0];
    expr[p] = outer[inner = inn, z = 99];
    expr[r1] = p.inner.cb[10, 5, 7];  // E008: add takes 2 args
    op io.out[int][r1];
}
