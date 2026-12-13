use[std.io];
declare func[my_func(a, b)] return[void] {
    expr[c] = a * b + 10;
    eval print[c];
}

declare func[main()] return[void] {
    expr[x] = 5;
    eval my_func[x, 4];
}
