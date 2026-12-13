// Even/odd classification with if/else and accumulation
// expect-out-raw: 99442016

use[std.io];

declare func[main] {
    expr[evens] = 0;
    expr[odds] = 0;
    expr[sum_e] = 0;
    expr[sum_o] = 0;

    // Process values 1 through 12 (unrolled)
    expr[v] = 1;
    if[v % 2 == 0] {
        expr[evens] = evens + 1;
        expr[sum_e] = sum_e + v;
    } else {
        expr[odds] = odds + 1;
        expr[sum_o] = sum_o + v;
    };

    expr[v] = 2;
    if[v % 2 == 0] {
        expr[evens] = evens + 1;
        expr[sum_e] = sum_e + v;
    } else {
        expr[odds] = odds + 1;
        expr[sum_o] = sum_o + v;
    };

    expr[v] = 3;
    if[v % 2 == 0] {
        expr[evens] = evens + 1;
        expr[sum_e] = sum_e + v;
    } else {
        expr[odds] = odds + 1;
        expr[sum_o] = sum_o + v;
    };

    expr[v] = 4;
    if[v % 2 == 0] {
        expr[evens] = evens + 1;
        expr[sum_e] = sum_e + v;
    } else {
        expr[odds] = odds + 1;
        expr[sum_o] = sum_o + v;
    };

    expr[v] = 5;
    if[v % 2 == 0] {
        expr[evens] = evens + 1;
        expr[sum_e] = sum_e + v;
    } else {
        expr[odds] = odds + 1;
        expr[sum_o] = sum_o + v;
    };

    expr[v] = 6;
    if[v % 2 == 0] {
        expr[evens] = evens + 1;
        expr[sum_e] = sum_e + v;
    } else {
        expr[odds] = odds + 1;
        expr[sum_o] = sum_o + v;
    };

    expr[v] = 7;
    if[v % 2 == 0] {
        expr[evens] = evens + 1;
        expr[sum_e] = sum_e + v;
    } else {
        expr[odds] = odds + 1;
        expr[sum_o] = sum_o + v;
    };

    expr[v] = 8;
    if[v % 2 == 0] {
        expr[evens] = evens + 1;
        expr[sum_e] = sum_e + v;
    } else {
        expr[odds] = odds + 1;
        expr[sum_o] = sum_o + v;
    };

    // Output separator
    eval io.out[int][99];

    // Output: evens_count, odds_count, sum_evens, sum_odds
    eval io.out[int][evens];
    eval io.out[int][odds];
    eval io.out[int][sum_e];
    eval io.out[int][sum_o];
}
