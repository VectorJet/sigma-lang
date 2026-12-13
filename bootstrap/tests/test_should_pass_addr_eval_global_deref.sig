// Positive test: addr[global] through eval with deref
// Verifies that addr[global] correctly passes a pointer through eval,
// and that dereferencing the pointer gives the expected value (42).
// expect-halt
// expect-out-raw: 42

use[std.io];

const[int][global_x] = 42;

declare func[foo(p)] {
    expr[val] = deref[p];
    op io.out[int][val];
}

declare func[main]() return[void] {
    eval foo[addr[global_x]];
    halt;
}
