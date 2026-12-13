// Named field write via op set[p.x] = val
// Covers: single field write, both fields write, write-then-read-back
// expect-out-raw: 42100200

use[std.io];

store[point] {
    var[x];
    var[y];
}

declare func[main]() return[void] {
    // Test 1: write to field x, read back
    expr[p] = point[x = 1, y = 2];
    op set[p.x] = 42;
    expr[vx] = p.x;
    op io.out[int][vx];

    // Test 2: write to both fields, read both back
    expr[q] = point[x = 10, y = 20];
    op set[q.x] = 100;
    op set[q.y] = 200;
    expr[qx] = q.x;
    expr[qy] = q.y;
    op io.out[int][qx];
    op io.out[int][qy];
}
