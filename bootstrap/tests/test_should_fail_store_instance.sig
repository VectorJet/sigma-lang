// Spec §6: multiple store instances via bracket syntax
use[std.io];

store[point] {
    var[x];
    var[y];
}

declare func[main]() return[void] {
    expr[p1] = point[x = 1, y = 2];
    expr[p2] = point[x = 3, y = 4];
}
