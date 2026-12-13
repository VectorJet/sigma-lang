use[std.io];

declare func[main]() return[void] {
    expr[x] = 10;
    match[x] {
        [10] { eval io.out[int][1]; };
        [10] { eval io.out[int][2]; };
        []   { eval io.out[int][3]; };
    };
}
