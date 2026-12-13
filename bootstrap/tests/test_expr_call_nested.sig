// expect-out-raw: 10

use[std.io];

declare func[add(a, b)] return[num] {
    expr[res] = a + b;
}

declare func[main()] return[void] {
    expr[x] = add[add[1, 2], add[3, 4]];
    eval print[x];
}
