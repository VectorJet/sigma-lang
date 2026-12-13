// Expected failure: a += compound op on a str-typed store scalar field
// inside a store op body must fail with error[E004] (numeric target
// required, for parity with the limit-step .ce_assign_need_int rule).
// expect-error: 1 error[S004]

use[std.io];

store[bag] {
    str[msg];

    declare op[bad()] {
        op set[msg] += 1;
    };
}

declare func[main] {
    halt;
}
