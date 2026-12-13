// expect-error: 1 error[C028]

use[std.io];

store[point] {
    var[x];
    var[y];
}

declare func[read_x(p)] return[void] {
    expr[v] = p.x;
    op io.out[int][v];
}

declare func[main]() return[void] {
    expr[p] = point[x = 1, y = 2];
    eval read_x[p];
}
