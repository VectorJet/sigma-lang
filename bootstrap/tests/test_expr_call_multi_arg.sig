// expect-out-raw: 60

use[std.io];

declare func[sum3(a, b, c)] return[num] {
    expr[res] = a + b + c;
}

declare func[main()] return[void] {
    expr[x] = sum3[10, 20, 30];
    eval print[x];
}
