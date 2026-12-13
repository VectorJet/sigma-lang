use[std.io];
declare func[main()] return[void] {
    expr[x] = 5 * 10 + 2;
    eval println[x];
    
    expr[y] = 100 - x;
    eval println[y];
    
    expr[is_big] = 1;
    
    is_big -> {
        eval println[999];
    }
    
    limit[i = 0][i < 3][i += 1] {
        expr[x] = x + 1;
        eval println[x];
    }
}
