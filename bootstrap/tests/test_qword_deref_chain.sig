// Test: nested deref pointer-chain: op set[qword[deref[ptr]]] = val
// deref[ptr] reads a byte from address ptr, then qword attempts a qword write
// to that byte value as an address. With x=0, the first byte is 0, so the
// qword null deref check fires — verifying the nested codegen path works.
// expect-halt

use[std.io];

store[point] {
    var[x];
    var[y];
}

declare func[main]() return[void] {
    // p points to store instance data; x=0 means first byte is 0
    expr[p] = point[x = 0, y = 99];

    // deref[p] reads first byte of instance data (0 = byte at address p)
    // qword[0] tries qword write at address 0 → null deref check fires
    op set[qword[deref[p]]] = 12345;
    halt;
}
