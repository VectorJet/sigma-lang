// Named field access on store instances passed as function params
// Uses typed parameter syntax (p[point]) to enable p.x inside functions
// expect-out-raw: 10202099

use[std.io];

store[point] {
    var[x];
    var[y];
}

// Function with typed param: read p.x and p.y, print both
declare func[dump(p[point])] return[void] {
    expr[vx] = p.x;
    expr[vy] = p.y;
    op io.out[int][vx];
    op io.out[int][vy];
}

// Function with typed param: return double of p.x
declare func[double_x(p[point])] return[num] {
    p.x * 2
}

// Function with typed param: write to p.x
declare func[set_x(p[point], val)] return[void] {
    op set[p.x] = val;
}

declare func[main]() return[void] {
    // Test 1: read fields via typed param
    expr[p1] = point[x = 10, y = 20];
    eval dump[p1];

    // Test 2: field access in expression, returned from function
    expr[r] = double_x[p1];
    op io.out[int][r];

    // Test 3: write to field via typed param
    eval set_x[p1, 99];
    expr[vx] = p1.x;
    op io.out[int][vx];
}
