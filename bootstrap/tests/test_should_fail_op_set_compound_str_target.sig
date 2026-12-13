// Negative test: compound bitwise update ops in op set[...] require an
// int-typed target, for parity with the limit-step .ce_assign_need_int rule.
// `s &= "x"` where s is str must be rejected with error[E004].
// expect-error: 1 error[S004]

use[std.io];

declare func[main]() return[void] {
    expr[s] = "abc";
    op set[s] &= "x";
}
