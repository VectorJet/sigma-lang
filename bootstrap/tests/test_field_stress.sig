// Stress test combining all named field features:
// read, write, if/elif/else, arithmetic, typed params, qword reads, 3-field stores,
// cross-function mutation, and multiple store types
// expect-out-raw: 1050801113335554248999994444499999444441002003009999944444777155477788850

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

store[rect] {
    var[w];
    var[h];
}

// Typed param functions for cross-function testing
declare func[dump(p[point])] return[void] {
    expr[vx] = p.x;
    expr[vy] = p.y;
    op io.out[int][vx];
    op io.out[int][vy];
}

declare func[set_x(p[point], val)] return[void] {
    op set[p.x] = val;
}

declare func[set_y(p[point], val)] return[void] {
    op set[p.y] = val;
}

declare func[double_x(p[point])] return[num] {
    p.x * 2
}

declare func[main]() return[void] {
    // ── Part 1: Basic read and write ──
    expr[p] = point[x = 10, y = 20];

    // 1. Named field read
    expr[v1] = p.x;
    op io.out[int][v1];

    // 2. Named field write + read back
    op set[p.x] = 50;
    expr[v2] = p.x;
    op io.out[int][v2];

    // 3. Write both fields + arithmetic
    op set[p.y] = 30;
    expr[v3] = p.x + p.y;
    op io.out[int][v3];

    // ── Part 2: if/elif/else with fields ──
    // 4. if with field == literal
    if[p.x == 50] {
        op io.out[int][111];
    }

    // 5. elif with field
    if[p.x == 0] {
        op io.out[int][222];
    } elif[p.y == 30] {
        op io.out[int][333];
    }

    // 6. else with field
    if[p.x == 0] {
        op io.out[int][444];
    } else {
        op io.out[int][555];
    }

    // ── Part 3: Field arithmetic ──
    // 7. Multiplication
    op set[p.x] = 6;
    op set[p.y] = 7;
    expr[v4] = p.x * p.y;
    op io.out[int][v4];

    // 8. Chained arithmetic
    expr[v5] = p.x * p.y + p.x;
    op io.out[int][v5];

    // ── Part 4: qword read after named write ──
    op set[p.x] = 99999;
    op set[p.y] = 44444;
    expr[v6] = qword[p];
    op io.out[int][v6];
    expr[v7] = qword[p + 8];
    op io.out[int][v7];

    // 11-12. Named read after qword (symmetry)
    expr[v8] = p.x;
    op io.out[int][v8];
    expr[v9] = p.y;
    op io.out[int][v9];

    // ── Part 5: 3-field store (color[r,g,b]) ──
    expr[c] = color[r = 1, g = 2, b = 3];
    op set[c.r] = 100;
    op set[c.g] = 200;
    op set[c.b] = 300;
    expr[v10] = c.r;
    op io.out[int][v10];
    expr[v11] = c.g;
    op io.out[int][v11];
    expr[v12] = c.b;
    op io.out[int][v12];

    // ── Part 6: Typed param: read via function ──
    eval dump[p];

    // ── Part 7: Typed param: write via function ──
    eval set_x[p, 777];
    expr[v13] = p.x;
    op io.out[int][v13];

    // ── Part 8: Typed param: return expression ──
    expr[v14] = double_x[p];
    op io.out[int][v14];

    // ── Part 9: Cross-function: write in one, read from another ──
    eval set_y[p, 888];
    eval dump[p];

    // ── Part 10: Multiple store types ──
    expr[r] = rect[w = 5, h = 10];
    op set[r.w] = 20;
    op set[r.h] = 30;
    expr[v15] = r.w + r.h;
    op io.out[int][v15];
}
