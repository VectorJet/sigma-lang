// Test: qword-level write via op set[qword[ptr]] = val
// Verifies symmetric read/write of values > 255
// expect-out-raw: 121234567890

use[std.io];

store[point] {
    var[x];
    var[y];
}

declare func[main]() return[void] {
    // Create a point instance with initial values
    expr[p] = point[x = 1, y = 2];

    // Read initial values via qword[ptr]
    expr[vx] = qword[p];
    expr[vy] = qword[p + 8];
    op io.out[int][vx];
    op io.out[int][vy];

    // Write new values > 255 via qword-level write
    op set[qword[p]] = 12345;
    op set[qword[p + 8]] = 67890;

    // Read back via qword[ptr] to verify
    expr[vx2] = qword[p];
    expr[vy2] = qword[p + 8];
    op io.out[int][vx2];
    op io.out[int][vy2];
}
