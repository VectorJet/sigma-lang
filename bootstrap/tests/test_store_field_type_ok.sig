// Positive test: assign int (42) to store field typed int | null
// The semantic checker should accept this since int is compatible with int|null.
// expect-out-raw: 42

use[std.io];

store[container] {
    int | null [val];
}

declare func[main]() return[void] {
    op set[container[val]] = 42;
    op io.out[int][container[val]];
}
