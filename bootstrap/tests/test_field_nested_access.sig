// Nested/chained dot access: outer.inner.x
// Tests: read, write, arithmetic, if-conditions, and two-level chaining
// expect-out-raw: 1020429942111999995777

use[std.io];

store[inner] {
    var[x];
    var[y];
}

store[outer] {
    var[inner];
    var[z];
}

declare func[main]() return[void] {
    expr[inn] = inner[x = 10, y = 20];
    expr[inn2] = inner[x = 5, y = 7];
    expr[out] = outer[inner = inn, z = 99];

    // Test 1: chained read
    expr[v1] = out.inner.x;
    op io.out[int][v1];

    // Test 2: read different field
    expr[v2] = out.inner.y;
    op io.out[int][v2];

    // Test 3: chained write + read back
    op set[out.inner.x] = 42;
    expr[v3] = out.inner.x;
    op io.out[int][v3];

    // Test 4: write, verify via named field (out.z unchanged)
    expr[v4] = out.z;
    op io.out[int][v4];

    // Test 5: chained arithmetic: out.inner.x + out.inner.y
    op set[out.inner.x] = 30;
    op set[out.inner.y] = 12;
    expr[sum] = out.inner.x + out.inner.y;
    op io.out[int][sum];

    // Test 6: chained comparison in if
    if[out.inner.x == 30] {
        op io.out[int][111];
    }

    // Test 7: chained access with value > 255
    op set[out.inner.x] = 99999;
    expr[v5] = out.inner.x;
    op io.out[int][v5];

    // Test 8: swap inner instances and verify
    expr[out2] = outer[inner = inn2, z = 77];
    expr[v6] = out2.inner.x;
    op io.out[int][v6];
    expr[v7] = out2.inner.y;
    op io.out[int][v7];
    expr[v8] = out2.z;
    op io.out[int][v8];
}
