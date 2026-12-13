// Test: dot access to a PRIVATE store vec declared in the current file
// must fail with error[E036] — the store variable exists but is not
// public. (Public same-file fields are reachable via the same dot form.)
// expect-error: 1 error[C036]

use[std.io];

store[mystore] {
    vec[byte][secret_buf] size[16];  // default: private (no 'public' keyword)
    public var[open];
}

declare func[main()] return[void] {
    expr[p] = mystore.secret_buf;
}
