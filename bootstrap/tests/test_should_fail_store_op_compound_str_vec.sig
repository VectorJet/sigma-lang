// Expected failure: a compound bitwise op on a store vec[str] field inside a
// store op body must fail with error[E004] (int-typed target required, for
// parity with the limit-step .ce_assign_need_int rule).
// expect-error: 1 error[S004]

use[std.io];

store[bag] {
    vec[str][lst] size[4];

    declare op[bad()] {
        op set[lst[0]] |= 1;
    };
}

declare func[main] {
    halt;
}
