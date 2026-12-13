// expect-error: 1 error[P001]

use[std.io];

declare func[main]() return[void] {
    expr[42] = 10;
}
