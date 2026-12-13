// expect-out-raw: 50

use[std.io];

store[point] {
    var[x];
    var[y];
}

declare func[double(v)] return[num] {
    v * 2
}

declare func[main]() return[void] {
    expr[p] = point[x = 25, y = 50];
    expr[d] = double[p.x];
    op io.out[int][d];
}
