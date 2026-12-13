// E038: calling a non-function field through a nested instance chain.
// p.inner.x is an int value slot — invoking it with brackets is a call to
// a non-function field, reported precisely instead of falling through to
// the array-indexing E027.
// expect-error: 1 error[S038]

use[std.io];

store[inner] {
    var[x];
    var[y];
}

store[outer] {
    var[inner];
    var[z];
}

declare func[main()] return[void] {
    expr[inn] = inner[x = 5, y = 7];
    expr[p] = outer[inner = inn, z = 99];
    expr[r1] = p.inner.x[10, 5];  // E038: x is an int field, not callable
    op io.out[int][r1];
}
