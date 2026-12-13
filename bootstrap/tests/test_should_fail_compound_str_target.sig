// expect-error: 1 error[S004]

use[std.io];

declare func[main]() return[void] {
    expr[s] = "abc";
    limit[][s != ""][s &= "x"] { }
}
