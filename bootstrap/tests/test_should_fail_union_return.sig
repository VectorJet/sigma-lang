// Expected failure: func declares return[int | str] but returns a bool (true)
// Union type int | str should accept both int and str values, but reject bool.
// expect-error: 1 error[S006]

use[std.io];

declare func[main] return[int | str] {
    true
}
