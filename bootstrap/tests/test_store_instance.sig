// Test: store instances via bracket syntax
// Creates two point instances, reads fields via qword[ptr] for values > 255
// expect-out-raw: 25629999

use[std.io];

store[point] {
    var[x];
    var[y];
}

declare func[main]() return[void] {
    // Create two point instances with values > 255 to demonstrate qword reads
    expr[p1] = point[x = 256, y = 2];
    expr[p2] = point[x = 9999, y = 4];

    // Read p1.x via qword deref (full 8-byte read)
    expr[v1] = qword[p1];
    op io.out[int][v1];

    // Read p1.y via qword deref (field offset 8)
    expr[v2] = qword[p1 + 8];
    op io.out[int][v2];

    // Read p2.x via qword deref
    expr[v3] = qword[p2];
    op io.out[int][v3];
}
