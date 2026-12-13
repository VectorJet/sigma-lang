// expect-error: 1 error[P002]

use[std.io];

declare func[main]() return[void] {
    expr[x] = 10;
    op io.out[str]["starting\n"];
