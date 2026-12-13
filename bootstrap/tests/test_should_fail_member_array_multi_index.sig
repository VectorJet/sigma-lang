// expect-error: 1 error[C027]

use[std.io];

declare func[main()] return[void] {
    vec[byte][arr] size[8];
    expr[x] = arr[0, 1];
    eval print[x];
}
