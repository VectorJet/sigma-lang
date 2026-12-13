use[std.io];

declare func[main()] return[void] {
    expr[arr] = 100;
    expr[w] = 1;
    expr[x] = 1;
    expr[y] = arr;
    expr[z] = arr + x + 1;
    eval print[x];

    // Test tab escape
    op io.out[str]["before\tafter\n"];

    // Test double-quote escape
    op io.out[str]["she said \"hello\""];
}
