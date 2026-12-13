// Named field write then read back via qword[p + offset]
// Verifies that op set[p.x] produces the correct bytes at the right offset
// expect-out-raw: 99999444449999944444

use[std.io];

store[point] {
    var[x];
    var[y];
}

declare func[main]() return[void] {
    expr[p] = point[x = 1, y = 2];

    // Write via named field access
    op set[p.x] = 99999;
    op set[p.y] = 44444;

    // Read back via qword[ptr + offset] (raw memory read)
    expr[vx] = qword[p];        // offset 0 = field x
    op io.out[int][vx];
    expr[vy] = qword[p + 8];    // offset 8 = field y
    op io.out[int][vy];

    // Also verify via named read (should match)
    expr[vx2] = p.x;
    op io.out[int][vx2];
    expr[vy2] = p.y;
    op io.out[int][vy2];
}
