// expect-error: 1 error[P001]

use[std.io];

declare func[main]() return[void] {
    expr[x] = 5;
    pred[bool][x > 0] {
        op io.out[str]["pos\n"];
    }
}
