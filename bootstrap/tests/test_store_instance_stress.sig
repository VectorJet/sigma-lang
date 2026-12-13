// Stress test: many store instances to verify no stack overlap
// Creates 12 point instances with unique values and reads back all x fields
// expect-out-raw: 123456789101112

use[std.io];

store[point] {
    var[x];
    var[y];
}

declare func[main]() return[void] {
    // Create 12 point instances — each gets its own stack space
    expr[p1] = point[x = 1, y = 10];
    expr[p2] = point[x = 2, y = 20];
    expr[p3] = point[x = 3, y = 30];
    expr[p4] = point[x = 4, y = 40];
    expr[p5] = point[x = 5, y = 50];
    expr[p6] = point[x = 6, y = 60];
    expr[p7] = point[x = 7, y = 70];
    expr[p8] = point[x = 8, y = 80];
    expr[p9] = point[x = 9, y = 90];
    expr[p10] = point[x = 10, y = 100];
    expr[p11] = point[x = 11, y = 110];
    expr[p12] = point[x = 12, y = 120];

    // Read back all x values via qword — verify no overlap
    expr[v1] = qword[p1];
    op io.out[int][v1];

    expr[v2] = qword[p2];
    op io.out[int][v2];

    expr[v3] = qword[p3];
    op io.out[int][v3];

    expr[v4] = qword[p4];
    op io.out[int][v4];

    expr[v5] = qword[p5];
    op io.out[int][v5];

    expr[v6] = qword[p6];
    op io.out[int][v6];

    expr[v7] = qword[p7];
    op io.out[int][v7];

    expr[v8] = qword[p8];
    op io.out[int][v8];

    expr[v9] = qword[p9];
    op io.out[int][v9];

    expr[v10] = qword[p10];
    op io.out[int][v10];

    expr[v11] = qword[p11];
    op io.out[int][v11];

    expr[v12] = qword[p12];
    op io.out[int][v12];
}
