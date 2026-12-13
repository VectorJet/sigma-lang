use[std.io];

declare func[calc(x[int], y[int], z[int])] return[void] {
    expr[r] = x + y * z;
    op io.out[int][r];
}

declare func[main]() return[void] {
    eval calc[3, 4, 5];
}
