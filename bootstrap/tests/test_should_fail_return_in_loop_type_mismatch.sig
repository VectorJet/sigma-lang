// Expected failure: func declares return[int] but explicit return value "hello" (str)
// inside a limit loop body should be rejected by the semantic checker.
// expect-error: 1 error[S006]

use[std.io];

declare func[bad()] return[int] {
    limit[i = 0][i < 10][i += 1] {
        return "hello";
    };
    return 0;
}

declare func[main]() return[void] {
    expr[y] = bad[];
    op io.out[int][y];
}
