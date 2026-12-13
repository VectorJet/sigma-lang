// expect-out-raw: 42

use[std.io];

store[point] {
    var[x];
    var[y];
}

declare func[main]() return[void] {
    expr[p] = point[x = 42, y = 7];
    expr[v] = p.x;
    op io.out[int][v];
}
