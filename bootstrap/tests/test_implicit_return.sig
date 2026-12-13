use[std.io];

declare func[add(x, y)] return[num] {
    expr[z] = x + y;
    z
}

declare func[double(n)] return[num] {
    n * 2
}

declare func[main()] return[void] {
    expr[r] = add[3, 4];
    eval println[r];
    expr[d] = double[6];
    eval println[d];
    expr[chain] = double[add[1, 2]];
    eval println[chain];
}
