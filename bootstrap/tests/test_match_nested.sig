use[std.io];

declare func[main]() return[void] {
    expr[x] = 1;
    expr[y] = 2;

    if[x == 1] {
        match[y] {
            [2] {
                limit[i = 0][i < 2][i += 1] {
                    match[i] {
                        [0] { eval io.out[int][100]; };
                        [1] { eval io.out[int][200]; };
                    };
                }
            };
        };
    };
}
