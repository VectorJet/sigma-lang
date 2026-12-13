// Test: write to store fields via typed-param functions inside limit loops.
// Verifies that field writes via eval inside loop bodies work correctly:
// - Loop counter as write value
// - Expression using loop counter (i * 10) as write value
// - Accumulating writes to a field (sum += i)
// - Reading back via typed-param function inside loop
// - Final state verification after loop
// expect-out-raw: 012344401012124010

use[std.io];

store[point] {
    var[x];
    var[y];
    var[sum];
}

// Set field x
declare func[set_x(p[point], val)] return[void] {
    op set[p.x] = val;
}

// Set field y
declare func[set_y(p[point], val)] return[void] {
    op set[p.y] = val;
}

// Accumulate: sum += val
declare func[add_sum(p[point], val)] return[void] {
    op set[p.sum] = p.sum + val;
}

// Read field x
declare func[read_x(p[point])] return[num] {
    p.x
}

// Dump all fields
declare func[dump(p[point])] return[void] {
    expr[vx] = p.x;
    expr[vy] = p.y;
    expr[vsum] = p.sum;
    op io.out[int][vx];
    op io.out[int][vy];
    op io.out[int][vsum];
}

declare func[main]() return[void] {
    // Initialize store instance
    expr[p] = point[x = 0, y = 0, sum = 0];

    // Loop 1: i = 0 to 4, write x=i, y=i*10, sum+=i, read back each iteration
    limit[i = 0][i < 5][i += 1] {
        eval set_x[p, i];
        eval set_y[p, i * 10];
        eval add_sum[p, i];
        expr[v] = read_x[p];
        op io.out[int][v];
    }
    // After loop 1: x=4, y=40, sum=10

    // Verify final state after loop
    eval dump[p];

    // Loop 2: i = 0 to 2, write x = i + 10
    limit[i = 0][i < 3][i += 1] {
        eval set_x[p, i + 10];
    }
    // After loop 2: x=12 (last iteration i=2, 2+10=12), y=40, sum=10

    // Read final x
    expr[final_x] = p.x;
    op io.out[int][final_x];

    // Verify all fields
    eval dump[p];
}
