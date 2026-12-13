// expect-out-raw: 99

use[std.io];

store[point] {
    var[x];
    var[y];
}

declare func[main] {
    expr[p] = point[x = 5, y = 10];
    expr[v] = p.x;
    if[v == 5] {
        eval io.out[int][99];
    } else {
        eval io.out[int][0];
    };
}
