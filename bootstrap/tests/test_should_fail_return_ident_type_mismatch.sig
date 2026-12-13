// Expected failure: func declares return[int] but explicit return value is x (str param)
// The semantic checker's cs_return_stmt handler should detect the type mismatch
// between the declared return[int] and the expr type of x (str).
// expect-error: 1 error[S006]

use[std.io];

declare func[bad(x[str])] return[int] {
    return x;
}

declare func[main]() return[void] {
    expr[y] = bad["hello"];
    op io.out[int][y];
}
