// expect-error: 1 '[]' default arm must be the last arm in match

use[std.io];

declare func[main]() return[void] {
    expr[x] = 10;
    match[x] {
        [] { eval io.out[int][0]; };
        [] { eval io.out[int][1]; };
    };
}
