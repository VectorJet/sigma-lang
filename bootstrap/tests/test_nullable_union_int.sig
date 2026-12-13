// Test: assigning int to int | null store field
// Verifies that int is compatible with nullable union types.
// expect-out-raw: 42

use[std.io];

store[container] {
    int | null [val];
}

declare func[main]() return[void] {
    op set[container[val]] = 42;
    op io.out[int][container[val]];
}
