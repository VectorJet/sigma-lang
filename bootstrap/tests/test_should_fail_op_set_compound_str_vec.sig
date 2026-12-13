// Negative test: compound bitwise update ops on vec-element targets require an
// int-typed element, for parity with the limit-step .ce_assign_need_int rule.
// `names[0] |= 1` on a vec[str] must be rejected with error[E004].
// expect-error: 1 error[S004]

use[std.io];

declare func[main]() return[void] {
    vec[str][names] size[4];
    op set[names[0]] |= 1;
}
