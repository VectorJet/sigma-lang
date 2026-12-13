// Test: use store field values as limit loop bounds.
// Covers: field in condition slot, field-modified-by-loop as subsequent bound,
// and re-binding field for a smaller loop.
// expect-out-raw: 012340123456789012

use[std.io];

store[point] {
    var[x];
    var[y];
}

declare func[main]() return[void] {
    expr[p] = point[x = 5, y = 10];

    // Loop 1: use p.x (5) as upper bound, prints 0..4
    limit[i = 0][i < p.x][i += 1] {
        op io.out[int][i];
    }

    // Loop 2: use p.y (10) as upper bound, prints 0..9
    limit[i = 0][i < p.y][i += 1] {
        op io.out[int][i];
    }

    // Reset p.x to 3, use as bound
    op set[p.x] = 3;
    limit[i = 0][i < p.x][i += 1] {
        op io.out[int][i];
    }
}
