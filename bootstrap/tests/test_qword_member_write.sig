// Test: qword member access write via op set[qword[ptr][offset]] = val
// Uses qword deref with member index to write values > 255
// expect-out-raw: 129999944444

use[std.io];

store[point] {
    var[x];
    var[y];
}

declare func[main]() return[void] {
    // Create a point instance (p points to 16 bytes: x at +0, y at +8)
    expr[p] = point[x = 1, y = 2];

    // Read initial values
    expr[vx] = qword[p];
    op io.out[int][vx];
    expr[vy] = qword[p + 8];
    op io.out[int][vy];

    // Write new values via qword member access with offset
    op set[qword[p][0]] = 99999;    // write to offset 0 (field x)
    op set[qword[p][8]] = 44444;    // write to offset 8 (field y)

    // Read back via qword[ptr]
    expr[vx2] = qword[p];
    op io.out[int][vx2];
    expr[vy2] = qword[p + 8];
    op io.out[int][vy2];
}
