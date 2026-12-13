// Test: create two store instances, write different values to each via typed-param
// functions, then read both back. Verifies no cross-contamination between instances.
// expect-out-raw: 1020304011122233340111222777888111888

use[std.io];

store[point] {
    var[x];
    var[y];
}

// Write both fields via typed param
declare func[set_both(p[point], vx, vy)] return[void] {
    op set[p.x] = vx;
    op set[p.y] = vy;
}

// Write only field x via typed param
declare func[set_x(p[point], vx)] return[void] {
    op set[p.x] = vx;
}

// Read and print both fields
declare func[dump(p[point])] return[void] {
    expr[vx] = p.x;
    expr[vy] = p.y;
    op io.out[int][vx];
    op io.out[int][vy];
}

declare func[main]() return[void] {
    // Create two separate instances
    expr[p1] = point[x = 10, y = 20];
    expr[p2] = point[x = 30, y = 40];

    // Verify initial values differ
    eval dump[p1];          // "1020"
    eval dump[p2];          // "3040"

    // Write values to p1 via typed param
    eval set_both[p1, 111, 222];

    // Write different values to p2 (only field x)
    eval set_x[p2, 333];

    // Read both back — values should differ
    eval dump[p1];          // "111222"
    eval dump[p2];          // "33340"

    // Write p2 fully, verify p1 unchanged
    eval set_both[p2, 777, 888];
    eval dump[p1];          // "111222" (p1 unchanged)
    eval dump[p2];          // "777888"

    // Direct field reads from both instances in main
    expr[v1] = p1.x;        // 111
    expr[v2] = p2.y;        // 888
    op io.out[int][v1];
    op io.out[int][v2];
}
