// Test: write one store field from another field (op set[p.x] = p.y).
// Covers: same-instance copy, arithmetic with field source, cross-instance copy,
// via typed-param function, and swap via function.
// expect-out-raw: 20203050203020020302002003015525

use[std.io];

store[point] {
    var[x];
    var[y];
    var[z];
}

// Copy p.x to p.y via typed param
declare func[copy_x_to_y(p[point])] return[void] {
    op set[p.y] = p.x;
}

// Swap p.x and p.y via typed param
declare func[swap(p[point])] return[void] {
    expr[tmp] = p.x;
    op set[p.x] = p.y;
    op set[p.y] = tmp;
}

// Dump all fields
declare func[dump(p[point])] return[void] {
    expr[vx] = p.x;
    expr[vy] = p.y;
    expr[vz] = p.z;
    op io.out[int][vx];
    op io.out[int][vy];
    op io.out[int][vz];
}

declare func[main]() return[void] {
    expr[p] = point[x = 10, y = 20, z = 30];
    expr[q] = point[x = 100, y = 200, z = 300];

    // Test 1: same-instance field-to-field (p.x = p.y)
    op set[p.x] = p.y;
    eval dump[p];           // "202030"

    // Test 2: field arithmetic expression as source (p.x = p.y + p.z)
    op set[p.x] = p.y + p.z;
    eval dump[p];           // "502030"

    // Test 3: cross-instance field copy (p.x = q.y)
    op set[p.x] = q.y;
    eval dump[p];           // "2002030"

    // Test 4: via typed-param function (copy_x_to_y: p.y = p.x)
    eval copy_x_to_y[p];
    eval dump[p];           // "20020030"

    // Test 5: swap via typed-param function
    expr[p2] = point[x = 5, y = 15, z = 25];
    eval swap[p2];
    eval dump[p2];          // "15525"
}
