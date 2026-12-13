use[std.io];

declare func[main]() return[void] {
    expr[x] = 10;
    match[x] {
        [10] { eval io.out[int][100]; };
        [20] { eval io.out[int][200]; };
        []   { eval io.out[int][300]; };
    };

    expr[y] = 15;
    match[y] {
        [10, 15, 20] { eval io.out[int][150]; };
        []           { eval io.out[int][0]; };
    };

    expr[z] = 99;
    match[z] {
        [1] { eval io.out[int][1]; };
        []  { eval io.out[int][999]; };
    };

    expr[w] = 50;
    match[w] {
        [1] { eval io.out[int][1]; };
        [2] { eval io.out[int][2]; };
    };
    eval io.out[int][555];
}
