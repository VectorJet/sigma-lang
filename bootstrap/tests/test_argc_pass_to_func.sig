// Test: pass argc to a helper function that adds 10 and returns it
// argc == 1 -> result == 11
use[std.io];

declare func[add_ten(n[int])] return[int] {
    return n + 10;
}

declare func[main(argc[int])] return[void] {
    expr[result] = add_ten[argc];
    op io.out[int][result];
}
