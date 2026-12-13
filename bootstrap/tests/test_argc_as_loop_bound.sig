// Test: use argc as a loop bound
// argc == 1 -> loop runs once, prints i == 0
use[std.io];

declare func[main(argc[int])] return[void] {
    limit[i = 0][i < argc][i += 1] {
        op io.out[int][i];
    }
}
