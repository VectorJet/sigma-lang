// Direct named field access in if[] conditions (no intermediate variable needed)
// Tests: if[p.x == val], if[p.x < p.y], elif[p.y == val], nested if, else
// expect-out-raw: 113344667799

use[std.io];

store[point] {
    var[x];
    var[y];
}

store[rect] {
    var[w];
    var[h];
}

declare func[main]() return[void] {
    expr[p] = point[x = 5, y = 10];
    expr[r] = rect[w = 3, h = 4];

    // if with field == literal (true)
    if[p.x == 5] {
        op io.out[int][11];
    }

    // if with field == literal (false — skip)
    if[p.x == 99] {
        op io.out[int][22];
    }

    // if with field < field (5 < 10 = true)
    if[p.x < p.y] {
        op io.out[int][33];
    }

    // if with field + field == literal (5 + 10 == 15 = true)
    if[p.x + p.y == 15] {
        op io.out[int][44];
    }

    // elif with field (p.x == 99 is false, p.y == 10 is true)
    if[p.x == 99] {
        op io.out[int][55];
    } elif[p.y == 10] {
        op io.out[int][66];
    }

    // nested if with fields (p.x == 5 and p.y == 10 = true)
    if[p.x == 5] {
        if[p.y == 10] {
            op io.out[int][77];
        }
    }

    // else with field comparison (q.x == 99 false → else)
    expr[q] = point[x = 100, y = 200];
    if[q.x == 99] {
        op io.out[int][88];
    } else {
        op io.out[int][99];
    }

    // fields from different store types
    if[p.x < r.w] {
        op io.out[int][111];
    }
}
