// expect-error: 1 error[S004]

use[std.io];

declare func[main()] return[void] {
    expr[s] = "hello";
    expr[x] = 1;
    eval print[s + x];
}
