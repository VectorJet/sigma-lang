// Test: function receives two separate store instances via typed params,
// reads/writes fields from both in the same function body.
// expect-out-raw: 102010020011010020100200200100100

use[std.io];

store[point] {
    var[x];
    var[y];
}

store[dimen] {
    var[w];
    var[h];
}

// Function that reads and prints fields from BOTH store params
declare func[read_both(p[point], s[dimen])] return[void] {
    expr[vx] = p.x;
    expr[vy] = p.y;
    expr[vw] = s.w;
    expr[vh] = s.h;
    op io.out[int][vx];
    op io.out[int][vy];
    op io.out[int][vw];
    op io.out[int][vh];
}

// Function that combines fields from both stores in arithmetic: returns p.x + s.w
declare func[combine(p[point], s[dimen])] return[num] {
    p.x + s.w
}

// Function that reads from one store and writes to the other: sets p.x = s.w
declare func[xfer_xw(p[point], s[dimen])] return[void] {
    op set[p.x] = s.w;
}

declare func[main]() return[void] {
    // Initialize two different store types
    expr[p] = point[x = 10, y = 20];
    expr[s] = dimen[w = 100, h = 200];

    // Test 1: read_both reads fields from both store params
    eval read_both[p, s];

    // Test 2: combine uses fields from both stores in one expression
    expr[r] = combine[p, s];
    op io.out[int][r];

    // Test 3: xfer reads from s and writes to p (cross-store)
    eval xfer_xw[p, s];
    eval read_both[p, s];

    // Test 4: combine again after xfer
    expr[r2] = combine[p, s];
    op io.out[int][r2];

    // Test 5: direct field accesses from both stores in main
    expr[vx] = p.x;
    expr[vw] = s.w;
    op io.out[int][vx];
    op io.out[int][vw];
}
