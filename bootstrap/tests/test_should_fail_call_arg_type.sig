// Test: argument type mismatch in call to function
// expect-error: 1 error[S007]

use[std.io];

declare func[needs_int(a[int])] {
    op io.out[int][a];
}

declare func[main]() return[void] {
    eval needs_int["hello"];
}
