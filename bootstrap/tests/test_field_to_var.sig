// expect-out-raw: 165

use[std.io];

store[point] {
    var[x];
    var[y];
}

declare func[main]() return[void] {
    expr[p] = point[x = 77, y = 88];
    expr[a] = p.x;
    expr[b] = p.y;
    expr[c] = a + b;
    op io.out[int][c];
}
