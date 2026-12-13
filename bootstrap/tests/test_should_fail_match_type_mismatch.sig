// expect-error: 1 error[S004]

use[std.io];

declare func[main]() return[void] {
    expr[x] = 10;
    match[x] {
        ["hello"] {
            eval io.out[int][1];
        };
    };
}
