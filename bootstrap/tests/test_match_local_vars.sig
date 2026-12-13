use[std.io];

declare func[main]() return[void] {
    expr[code] = 2;

    match[code] {
        [1] {
            expr[loc1] = 111;
            eval io.out[int][loc1];
        };
        [2] {
            expr[loc2] = 222;
            eval io.out[int][loc2];
        };
        [] {
            expr[loc3] = 333;
            eval io.out[int][loc3];
        };
    };
}
