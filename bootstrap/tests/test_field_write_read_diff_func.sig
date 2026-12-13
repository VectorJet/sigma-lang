// Named field write inside one function body via typed param, then read from a different function
// Verifies that store instance mutations via typed params persist across function boundaries
// expect-out-raw: 100200300777888888

use[std.io];

store[point] {
    var[x];
    var[y];
}

// Function A: writes to p.x via named field access
declare func[set_x(p[point], val)] return[void] {
    op set[p.x] = val;
}

// Function B: writes to p.y via named field access (different function from set_x)
declare func[set_y(p[point], val)] return[void] {
    op set[p.y] = val;
}

// Function C: reads p.x from typed param (different function from set_x/set_y)
declare func[read_x(p[point])] return[num] {
    p.x
}

// Function D: reads p.y from typed param
declare func[read_y(p[point])] return[num] {
    p.y
}

// Function E: writes to both fields
declare func[set_both(p[point], vx, vy)] return[void] {
    op set[p.x] = vx;
    op set[p.y] = vy;
}

declare func[main]() return[void] {
    expr[p] = point[x = 1, y = 2];

    // Test 1: write via set_x, read via read_x (different function)
    eval set_x[p, 100];
    expr[vx] = read_x[p];
    op io.out[int][vx];

    // Test 2: write via set_y, read via read_y
    eval set_y[p, 200];
    expr[vy] = read_y[p];
    op io.out[int][vy];

    // Test 3: write via set_x again, verify read_x sees the new value
    eval set_x[p, 300];
    expr[vx2] = read_x[p];
    op io.out[int][vx2];

    // Test 4: set_both writes both fields, then read each via different functions
    eval set_both[p, 777, 888];
    expr[vx3] = read_x[p];
    expr[vy3] = read_y[p];
    op io.out[int][vx3];
    op io.out[int][vy3];

    // Test 5: verify no cross-contamination (read_y still has last value from set_both)
    expr[vy4] = read_y[p];
    op io.out[int][vy4];
}
