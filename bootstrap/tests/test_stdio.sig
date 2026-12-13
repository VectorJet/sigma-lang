use[std.io];
declare func[main()] return[void] {
    expr[x] = 42;
    eval println[x];
    
    limit[i = 0][i < 5][i += 1] {
        expr[x] = x + 10;
        eval println[x];
    }
}
