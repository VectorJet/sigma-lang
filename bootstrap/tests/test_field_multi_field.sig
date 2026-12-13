// expect-out-raw: 100200

use[std.io];

store[point] {
    var[x];
    var[y];
}

declare func[main]() return[void] {
    expr[p] = point[x = 100, y = 200];
    expr[vx] = p.x;
    expr[vy] = p.y;
    op io.out[int][vx];
    op io.out[int][vy];
}
