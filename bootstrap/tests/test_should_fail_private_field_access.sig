// Test: dot access to a PRIVATE store variable declared in the current
// file must fail with error[E036] — the store variable exists but is not
// public (default store vars are private; only `public var[...]` is
// accessible from outside the store).
// expect-error: 1 error[C036]

use[std.io];

store[mystore] {
    var[secret];       // default: private (no 'public' keyword)
    public var[open];  // explicitly public
}

declare func[main()] return[void] {
    // Accessing a same-file store's private var via dot should fail
    expr[x] = qword[mystore.secret];
}
