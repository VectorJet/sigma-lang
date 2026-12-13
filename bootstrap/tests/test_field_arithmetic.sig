// expect-out-raw: 30

use[std.io];

store[point] {
    var[x];
    var[y];
}

declare func[main]() return[void] {
    expr[p] = point[x = 10, y = 20];
    expr[sum] = p.x + p.y;
    op io.out[int][sum];
}
