// Test: main accepts both argc[int] and argv[ptr]
// argv is accepted as an opaque ptr type but unused here
// argc == 1 (binary name only)
use[std.io];

declare func[main(argc[int], argv[ptr])] return[void] {
    op io.out[int][argc];
}
