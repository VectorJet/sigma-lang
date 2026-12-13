// Test: main accepts argc[int] — print argc when run with no extra args
// argc == 1 (just the binary name)
use[std.io];

declare func[main(argc[int])] return[void] {
    op io.out[int][argc];
}
