// expect-error: 1 error[S004]

use[std.io];

declare func[main]() return[void] {
    expr[x] = 5;
    limit[][x < 100][x &= "y"] { }
}
