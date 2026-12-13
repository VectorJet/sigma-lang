// Test: arithmetic on argc — argc * 3 + 1
// argc == 1 -> 1 * 3 + 1 == 4
use[std.io];

declare func[main(argc[int])] return[void] {
    expr[result] = argc * 3 + 1;
    op io.out[int][result];
}
