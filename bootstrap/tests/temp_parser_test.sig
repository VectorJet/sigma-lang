
// skip

use[std.io];
store[user] {
    str[name];
}
declare func[add(x, y)] return[int] {
    expr[res] = x + y;
    eval num[res];
}
declare func[factorial(x)] return[int] {
    limit[100] {
        expr[iter] = x;
    }
    base[x -> 0] {
        expr[res] = 1;
    }
} return
declare func[main] {
    op io.out[str]["ok"];
}
