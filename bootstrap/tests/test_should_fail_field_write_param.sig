// expect-error: 1 error[C028]

use[std.io];

store[point] {
    var[x];
    var[y];
}

declare func[set_x(p, val)] return[void] {
    op set[p.x] = val;
}

declare func[main]() return[void] {
    expr[p] = point[x = 1, y = 2];
    eval set_x[p, 99];
}
