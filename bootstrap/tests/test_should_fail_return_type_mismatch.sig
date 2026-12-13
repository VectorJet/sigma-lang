// Expected failure: func declares return[str] but implicit return is int (42)
// expect-error: 1 error[S006]

use[std.io];

declare func[main] return[str] {
    42
}
