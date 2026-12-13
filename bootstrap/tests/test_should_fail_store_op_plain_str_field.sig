// Negative test: plain (non-compound) op set on a store str field with an int
// value must fail with E011 (parity with main's store-field check).
// expect-error: 1 error[S011]

use[std.io];

store[bag] {
    str[msg];

    declare op[bad()] {
        op set[msg] = 5;
    };
}

declare func[main] {
    halt;
}
