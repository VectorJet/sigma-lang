// Test: addr[p + 8] expression for store field offset addressing
// Uses addr[p + 8] to get address of field y, then reads/writes via qword
// expect-out-raw: 9977777

use[std.io];

store[point] {
    var[x];
    var[y];
}

declare func[main]() return[void] {
    // Create a point instance at address p
    expr[p] = point[x = 1, y = 99];

    // Read field y via addr[p + 8] — gets address of y, then qword deref
    expr[yaddr] = addr[p + 8];
    expr[vy] = qword[yaddr];
    op io.out[int][vy];

    // Write a new value via qword[addr[p + 8]]
    op set[qword[addr[p + 8]]] = 77777;

    // Read back field y to verify the write
    expr[vy2] = qword[p + 8];
    op io.out[int][vy2];
}
