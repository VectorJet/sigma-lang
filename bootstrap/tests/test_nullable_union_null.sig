// Test: assigning null to int | null store field
// Verifies that null is compatible with nullable union types.
// expect-out-raw: 0

use[std.io];

store[container] {
    int | null [val];
}

declare func[main]() return[void] {
    op set[container[val]] = null;
    op io.out[int][container[val]];
}
