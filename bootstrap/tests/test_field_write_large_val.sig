// Named field write of values > 255
// Tests: writing large values that span multiple bytes
// expect-out-raw: 99999655359223372036854775807-42

use[std.io];

store[point] {
    var[x];
    var[y];
}

declare func[main]() return[void] {
    expr[p] = point[x = 1, y = 2];

    // Write values > 255 (requires full qword store, not just byte)
    op set[p.x] = 99999;
    op set[p.y] = 65535;

    // Read back via named field access
    expr[vx] = p.x;
    op io.out[int][vx];
    expr[vy] = p.y;
    op io.out[int][vy];

    // Write near-max int64 values
    op set[p.x] = 9223372036854775807;
    expr[vx2] = p.x;
    op io.out[int][vx2];

    // Write negative values
    op set[p.y] = -42;
    expr[vy2] = p.y;
    op io.out[int][vy2];
}
