use[std.io];

declare func[calc(x[int], y[int])] return[int] {
    return x + y;
}

declare func[main]() return[void] {
    op io.out[int][calc[3, 4]];
}
