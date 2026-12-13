use[std.io];

declare func[fn_return_in_match(v)] return[num] {
    match[v] {
        [1] { return 10; };
        [2] { return 20; };
        []  { return 30; };
    };
    0
}

declare func[main]() return[void] {
    // 1. Single evaluation / single match execution
    mut expr[c] = 20;
    match[c] {
        [10, 11] { eval io.out[int][100]; };
        [20, 21] { eval io.out[int][200]; };
        []       { eval io.out[int][300]; };
    };

    // 2. Later value in multi-value arm matching
    expr[x] = 30;
    match[x] {
        [10, 20, 30] { eval io.out[int][333]; };
        []           { eval io.out[int][0]; };
    };

    // 3. Early return inside match arm
    eval io.out[int][fn_return_in_match[1]];
    eval io.out[int][fn_return_in_match[2]];
    eval io.out[int][fn_return_in_match[99]];

    // 4. String literal matching (pointer equality)
    expr[s] = "hello";
    match[s] {
        ["world"] { eval io.out[int][1]; };
        ["hello"] { eval io.out[int][2]; };
        []        { eval io.out[int][3]; };
    };

    // 5. Empty case body and empty default arm
    expr[a] = 1;
    match[a] {
        [1] {};
        []  {};
    };
    eval io.out[int][777];

    // 6. Negative integer case values
    expr[n] = -5;
    match[n] {
        [-5] { eval io.out[int][55]; };
        [5]  { eval io.out[int][5]; };
    };
}
