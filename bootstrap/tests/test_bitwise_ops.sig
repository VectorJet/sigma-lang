// test_bitwise_ops.sig — bitwise AND/OR/XOR, unary NOT, and C-style precedence
//
// Verifies:
//   a = 12 & 10        -> 8
//   b = 12 | 10        -> 14
//   c = 12 ^ 10        -> 6
//   d = 1 << 4         -> 16
//   e = -8 >> 2        -> -2   (arithmetic shift right, sign-extends)
//   f = ~5             -> -6   (bitwise NOT)
//   g = 2 + 3 << 1     -> 10   (add binds tighter than shift)
//   h = 1 | 2 ^ 3 & 2  -> 1    (precedence: & > ^ > |)
//   i = 15 & 10 & 7    -> 2    (left-associative chain)
//   j = 0 || 7         -> 7    (logical OR: right wins)
//   k = 1 && 3         -> 3    (logical AND: right wins)
//   l = 1 | 2 || 0     -> 3    ((1|2) || 0 — | binds tighter than ||)
//   m = 0 & 1 || 1     -> 1    ((0&1) || 1 — & binds tighter than ||)
//   n = 1 && 0 | 3     -> 3    (1 && (0|3) — | binds tighter than &&)
// expect-out-raw: 814616-2-6101273313

use[std.io];

declare func[main]() return[void] {
    expr[a] = 12 & 10;
    expr[b] = 12 | 10;
    expr[c] = 12 ^ 10;
    expr[d] = 1 << 4;
    expr[e] = -8 >> 2;
    expr[f] = ~5;
    expr[g] = 2 + 3 << 1;
    expr[h] = 1 | 2 ^ 3 & 2;
    expr[i] = 15 & 10 & 7;
    expr[j] = 0 || 7;
    expr[k] = 1 && 3;
    expr[l] = 1 | 2 || 0;
    expr[m] = 0 & 1 || 1;
    expr[n] = 1 && 0 | 3;

    // Expected output: "814616-2-6101273313"
    eval io.out[int][a];
    eval io.out[int][b];
    eval io.out[int][c];
    eval io.out[int][d];
    eval io.out[int][e];
    eval io.out[int][f];
    eval io.out[int][g];
    eval io.out[int][h];
    eval io.out[int][i];
    eval io.out[int][j];
    eval io.out[int][k];
    eval io.out[int][l];
    eval io.out[int][m];
    eval io.out[int][n];
}
