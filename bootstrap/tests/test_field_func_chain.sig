// Test: pass a store instance through a chain of 3+ functions.
// A writes p.x then calls B; B writes p.y then calls C; C reads and prints both fields.
// Verifies mutations persist correctly through the chain.
// expect-out-raw: 1020111222111222333444333444777888777888

use[std.io];

store[point] {
    var[x];
    var[y];
}

// Chain function A: writes field x, then calls B
declare func[A(p[point], vx, vy)] return[void] {
    op set[p.x] = vx;
    eval B[p, vy];
}

// Chain function B: writes field y, then calls C
declare func[B(p[point], vy)] return[void] {
    op set[p.y] = vy;
    eval C[p];
}

// Chain function C: reads both fields and prints them
declare func[C(p[point])] return[void] {
    expr[vx] = p.x;
    expr[vy] = p.y;
    op io.out[int][vx];
    op io.out[int][vy];
}

// Dump both fields (for independent verification)
declare func[dump(p[point])] return[void] {
    expr[vx] = p.x;
    expr[vy] = p.y;
    op io.out[int][vx];
    op io.out[int][vy];
}

declare func[main]() return[void] {
    // Initialize store instance
    expr[p] = point[x = 10, y = 20];

    // Verify initial state
    eval dump[p];           // "1020"

    // Chain 1: A(111, 222) → B(222) → C prints "111222"
    eval A[p, 111, 222];
    // Verify in main that both fields persisted
    eval dump[p];           // "111222"

    // Chain 2: A(333, 444) → B(444) → C prints "333444"
    eval A[p, 333, 444];
    eval dump[p];           // "333444"

    // Chain 3: A(777, 888) → B(888) → C prints "777888"
    eval A[p, 777, 888];
    eval dump[p];           // "777888"
}
