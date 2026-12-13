use[std.io];

// x + y * z  should be 3 + 4*5 = 23
declare func[calc(x[int], y[int], z[int])] return[int] {
    return x + y * z;
}

declare func[main]() return[void] {
    op io.out[int][calc[3, 4, 5]];
}
