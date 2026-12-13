// Expected failure: func declares return[int] but implicit return x == y (bool) is not int
// expect-error: 1 error[S006]

use[std.io];

declare func[bad(x[int], y[int])] return[int] {
    x == y
}

func[main] return[void] {
    halt;
}
