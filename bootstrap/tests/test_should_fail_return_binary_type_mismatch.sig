// Expected failure: func declares return[int] but explicit return value is x + 1 (str + int)
// The semantic checker should reject str+num in a return context
// expect-error: 1 error[S006]

use[std.io];

declare func[bad(x[str])] return[int] {
    return x + 1;
}

declare func[main]() return[void] {
    halt;
}
