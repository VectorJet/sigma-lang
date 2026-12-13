use[std.io];

declare func[main]() return[void] {
    expr[x] = 42;
    if[x == 42] {
        op io.out[str]["yes\n"];
    } elif[x == 0] {
        op io.out[str]["no\n"];
