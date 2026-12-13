use[std.io];
declare func[main()] return[void] {
    expr[x] = 5;
    
    limit[i = 0][i < 3][i += 1] {
        expr[x] = x * 2;
    }
    
    expr[is_large] = 1;
    
    is_large -> {
        eval sys_write[x];
    }
}
