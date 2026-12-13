// Should fail: return[str] but returning an int value (argc) — E006
// expect-error: 1 error[S006]

use[std.io];

declare func[wrap_argc(argc[int])] return[str] {
    return argc;
}

declare func[main] return[void] {
    op io.out[str][wrap_argc[1]];
}
