// Spec §10: implicit return via trailing expression (no semicolon)
// expect-error: 1 error[P001]

use[std.io];

declare func[add(x, y)] return[int] {
    expr[z] = x + y;
    z
}

declare func[main]() return[void] {
    expr[r] = add(2, 3);
    eval println[r];
}
