// Test: using store instances as function arguments and return values
// Demonstrates passing instance pointers to functions, using qword[ptr]
// to read field values > 255, and returning computed values from instances.
// expect-out-raw: 1000230004000

use[std.io];

store[point] {
    var[x];
    var[y];
}

// Function that takes an instance pointer and prints its x field (using qword read)
declare func[read_x(p)] return[void] {
    expr[v] = qword[p];
    op io.out[int][v];
}

// Function that takes an instance pointer and returns its y field (using qword read)
declare func[get_y(p)] return[num] {
    return qword[p + 8];
}

// Function that takes two instance pointers and returns sum of their x fields
declare func[sum_x(p1, p2)] return[num] {
    expr[x1] = qword[p1];
    expr[x2] = qword[p2];
    x1 + x2
}

declare func[main]() return[void] {
    // Create two point instances with values > 255
    expr[p1] = point[x = 1000, y = 2];
    expr[p2] = point[x = 3000, y = 4];

    // Pass instance pointer as function argument (eval call)
    eval read_x[p1];       // prints 1000

    // Get return value from function that uses qword read
    expr[y1] = get_y[p1];  // y1 = qword[p1 + 8] = 2
    op io.out[int][y1];    // prints 2

    // Pass second instance
    eval read_x[p2];       // prints 3000

    // Pass multiple instances to a function that sums their x fields
    expr[s] = sum_x[p1, p2]; // s = qword[p1] + qword[p2] = 1000 + 3000 = 4000
    op io.out[int][s];       // prints 4000
}
