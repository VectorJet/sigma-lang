use[std.io];
declare func[main()] return[void] {
    expr[x] = 10;
    expr[y] = 20;
    expr[z] = x + y + 12;
    eval print[z];
}
