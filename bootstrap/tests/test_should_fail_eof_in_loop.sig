// expect-error: 1 error[P002]

use[std.io];

declare func[main]() return[void] {
    limit[i = 0][i < 5][i = i + 1] {
        op io.out[str]["loop\n"];

