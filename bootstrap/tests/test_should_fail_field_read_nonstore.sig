// expect-error: 1 error[C028]

use[std.io];

store[point] {
    var[x];
    var[y];
}

declare func[main]() return[void] {
    expr[p] = 42;
    expr[v] = p.x;
    op io.out[int][v];
}
