// expect-error: 1 error[C029]

use[std.io];

store[point] {
    var[x];
    var[y];
}

declare func[main]() return[void] {
    expr[p] = point[x = 1, y = 2];
    expr[v] = p.bad;
    op io.out[int][v];
}
