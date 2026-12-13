// Test: multiple store types and multiple instances
// point has 2 fields (x, y), color has 3 fields (r, g, b)
// Creates instances of each and reads fields via qword[ptr + offset]
// expect-out-raw: 2562999945655357

use[std.io];

store[point] {
    var[x];
    var[y];
}

store[color] {
    var[r];
    var[g];
    var[b];
}

declare func[main]() return[void] {
    // Create two point instances with values > 255
    expr[p1] = point[x = 256, y = 2];
    expr[p2] = point[x = 9999, y = 4];

    // Create a color instance
    expr[c1] = color[r = 5, g = 65535, b = 7];

    // Read p1.x via qword (field offset 0)
    expr[v1] = qword[p1];
    op io.out[int][v1];

    // Read p1.y via qword (field offset 8)
    expr[v2] = qword[p1 + 8];
    op io.out[int][v2];

    // Read p2.x via qword (field offset 0)
    expr[v3] = qword[p2];
    op io.out[int][v3];

    // Read p2.y via qword (field offset 8)
    expr[v4] = qword[p2 + 8];
    op io.out[int][v4];

    // Read c1.r via qword (field offset 0)
    expr[v5] = qword[c1];
    op io.out[int][v5];

    // Read c1.g via qword (field offset 8)
    expr[v6] = qword[c1 + 8];
    op io.out[int][v6];

    // Read c1.b via qword (field offset 16)
    expr[v7] = qword[c1 + 16];
    op io.out[int][v7];
}
