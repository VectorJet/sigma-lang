// Test: store field layout and member access
// A compiler needs struct layout with correct field offsets for different types.
// Currently every store field gets resq 1 (8 bytes) regardless of type,
// and member access (store[field]) is treated as array indexing, not field lookup.
use[std.io];

store[point] {
    int[x];
    int[y];
}

declare func[main]() return[void] {
    op set[point[x]] = 42;
    op set[point[y]] = 99;
    eval println[point[x]];
}
