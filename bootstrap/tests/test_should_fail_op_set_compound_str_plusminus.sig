// Expected failure: += and -= compound ops in op set[...] require a
// numeric-typed target. Applying them to str-typed variables must fail
// with error[E004] (parity with the limit-step .ce_assign_need_int rule).
// expect-error: 1 error[S004]

use[std.io];

declare func[main]() return[void] {
    expr[s] = "abc";
    op set[s] += 1;    // str += int — E004
    op set[s] -= 1;    // str -= int — E004
}
