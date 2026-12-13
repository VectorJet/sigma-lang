// Expected failure: func declares return[int] but explicit return value is "hello" (str)
// expect-error: 1 error[S006]

use[std.io];

declare func[get_greeting()] return[int] {
    return "hello";
}

declare func[main]() return[void] {
    expr[x] = get_greeting[];
    op io.out[int][x];
}
