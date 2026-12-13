// E038: calling a non-function field on a store instance directly.
// inn.x is an int value slot — inn.x[args] is a call to a non-function
// field, reported precisely instead of the array-indexing E027.
// expect-error: 1 error[S038]

use[std.io];

store[inner] {
    func[int, int] return[int] [cb];
    var[x];
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[main()] return[void] {
    expr[inn] = inner[cb = addr[add], x = 5];
    expr[r1] = inn.x[10, 5];  // E038: x is an int field, not callable
    op io.out[int][r1];
}
