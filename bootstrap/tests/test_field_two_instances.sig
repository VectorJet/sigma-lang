// expect-out-raw: 111444

use[std.io];

store[point] {
    var[x];
    var[y];
}

declare func[main]() return[void] {
    expr[p1] = point[x = 111, y = 222];
    expr[p2] = point[x = 333, y = 444];
    expr[v1] = p1.x;
    expr[v2] = p2.y;
    op io.out[int][v1];
    op io.out[int][v2];
}
