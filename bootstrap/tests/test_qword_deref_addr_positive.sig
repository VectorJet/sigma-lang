// Test: positive pointer-chain read/write via qword[addr[var]]
// qword[addr[p + offset]] successfully reads/writes through a valid pointer chain.
// Uses addr[p + 8] to compute the address of field y, then qword reads/writes through it.
// expect-out-raw: 99177777

use[std.io];

store[point] {
    var[x];
    var[y];
}

declare func[main]() return[void] {
    // Create a store instance — p holds the address of the instance data
    expr[p] = point[x = 1, y = 99];

    // qword[addr[p + 8]] reads through a valid pointer chain:
    // 1. addr[p + 8] computes (value of p) + 8 = address of field y
    // 2. qword reads 8 bytes from that computed address
    // This demonstrates a working 2-deep pointer chain.
    expr[vy] = qword[addr[p + 8]];
    op io.out[int][vy];

    // qword[addr[p + 8]] also works for writes
    op set[qword[addr[p + 8]]] = 77777;

    // Read back to verify
    expr[vx] = qword[p];
    op io.out[int][vx];
    expr[vy2] = qword[p + 8];
    op io.out[int][vy2];
}
