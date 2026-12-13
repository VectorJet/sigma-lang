// Should fail: int + str is a type error (E004)
// argc is typed as int, adding a str literal must be rejected
// expect-error: 1 error[S004]

use[std.io];

declare func[main(argc[int])] return[void] {
    expr[bad] = argc + "hello";
    op io.out[str][bad];
}
