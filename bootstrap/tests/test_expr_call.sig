// expect-out-raw: 3

use[std.io];

declare func[add(a, b)] return[num] {
    expr[res] = a + b;
}

declare func[main()] return[void] {
    expr[x] = add[1, 2];
    eval print[x];
}
