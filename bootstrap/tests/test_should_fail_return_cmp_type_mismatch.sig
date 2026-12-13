// Expected failure: func declares return[int] but explicit return value is x > y (bool)
// expect-error: 1 error[S006]

use[std.io];

declare func[bad(x[int], y[int])] return[int] {
    return x > y;
}

func[main] return[void] {
    halt;
}
