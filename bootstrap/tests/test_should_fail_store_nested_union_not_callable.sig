// E038: invoking a non-func, non-vec union field (int | str) through a
// nested instance chain. The union has no func branch (and no vec branch),
// so it is not callable — reported precisely instead of the array-indexing
// E027 fallthrough.
// expect-error: 1 error[S038]

use[std.io];

store[inner] {
    int | str [u];
    var[x];
}

store[outer] {
    var[inner];
}

declare func[main()] return[void] {
    expr[inn] = inner[u = 5, x = 0];
    expr[p] = outer[inner = inn];
    expr[r1] = p.inner.u[10, 5];  // E038: int|str union field, not callable
    op io.out[int][r1];
}
