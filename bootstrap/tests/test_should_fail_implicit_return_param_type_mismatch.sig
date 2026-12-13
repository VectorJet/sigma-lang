// Expected failure: func declares return[int] but implicit return is x + 1 (str + int = str)
// expect-error: 1 error[S006]

use[std.io];

declare func[bad(x[str])] return[int] {
    x + 1
}

func[main] return[void] {
    halt;
}
