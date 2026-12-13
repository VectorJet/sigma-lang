// Test: triple-nested deref chain: qword[deref[deref[ptr]]]
// deref[p] reads first byte (0) → deref[0] triggers null deref check
// expect-halt

use[std.io];

store[point] {
    var[x];
    var[y];
}

declare func[main]() return[void] {
    // p points to store instance data; x=0 means first byte is 0
    expr[p] = point[x = 0, y = 99];

    // deref[p] reads byte at p = 0 (first byte of x=0)
    // deref[0] tries to read byte at address 0 → null deref check fires
    // qword never reached
    op set[qword[deref[deref[p]]]] = 12345;
    halt;
}
