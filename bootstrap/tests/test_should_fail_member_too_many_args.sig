// expect-error: 1 error[C026]

use[std.io];

declare func[huge(a1, a2, a3, a4, a5, a6, a7)] return[num] {
    expr[res] = 0;
}

declare func[main()] return[void] {
    expr[x] = huge[1, 2, 3, 4, 5, 6, 7];
    eval print[x];
}
