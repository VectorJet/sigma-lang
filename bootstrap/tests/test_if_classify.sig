// Grade classification with if/elif/else and variable accumulation
// expect-out-raw: 400700

use[std.io];

declare func[main] {
    expr[a_sum] = 0;
    expr[b_sum] = 0;

    // Score 95 -> A (add 100)
    if[95 >= 90] {
        expr[a_sum] = a_sum + 100;
    } elif[95 >= 80] {
        expr[a_sum] = a_sum + 1;
    } elif[95 >= 70] {
        expr[a_sum] = a_sum + 1;
    } else {
        expr[a_sum] = a_sum + 1;
    };

    // Score 83 -> B (add 200)
    if[83 >= 90] {
        expr[b_sum] = b_sum + 1;
    } elif[83 >= 80] {
        expr[b_sum] = b_sum + 200;
    } elif[83 >= 70] {
        expr[b_sum] = b_sum + 1;
    } else {
        expr[b_sum] = b_sum + 1;
    };

    // Score 77 -> C (add 300)
    if[77 >= 90] {
        expr[a_sum] = a_sum + 1;
    } elif[77 >= 80] {
        expr[a_sum] = a_sum + 1;
    } elif[77 >= 70] {
        expr[a_sum] = a_sum + 300;
    } else {
        expr[a_sum] = a_sum + 1;
    };

    // Score 45 -> F (add 500)
    if[45 >= 90] {
        expr[b_sum] = b_sum + 1;
    } elif[45 >= 80] {
        expr[b_sum] = b_sum + 1;
    } elif[45 >= 70] {
        expr[b_sum] = b_sum + 1;
    } else {
        expr[b_sum] = b_sum + 500;
    };

    // Output accumulated sums
    eval io.out[int][a_sum];
    eval io.out[int][b_sum];
}
