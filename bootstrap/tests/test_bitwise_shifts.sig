// test_bitwise_shifts.sig — shift operators << / >> with variables,
// hardware count masking, and compile-time folding in vec sizes.
//
//   vec size [1 << 4] folds at parse time to 16 (zork_eval_const_expr)
//   a = 1 << 3          -> 8
//   b = 256 >> 3        -> 32
//   c = -64 >> 3        -> -8   (arithmetic shift)
//   d = 1 << 66         -> 4    (x86 masks the count by 63)
//   e = 1 << 2 << 3     -> 32   (left-assoc)
//   f = (1 << 8) - 1    -> 255
//   g = buf[15]         -> 90   (vec allocated with folded size 16)
// expect-out-raw: 832-843225590

use[std.io];

vec[byte][buf] size[1 << 4];

declare func[main]() return[void] {
    expr[n] = 3;
    expr[a] = 1 << n;
    expr[b] = 256 >> n;
    expr[c] = -64 >> n;
    expr[d] = 1 << 66;
    expr[e] = 1 << 2 << 3;
    expr[f] = (1 << 8) - 1;

    // Write to the last byte of the folded 16-byte vec
    op set[buf[15]] = 90;
    expr[g] = buf[15];

    // Expected output: "832-843225590"
    eval io.out[int][a];
    eval io.out[int][b];
    eval io.out[int][c];
    eval io.out[int][d];
    eval io.out[int][e];
    eval io.out[int][f];
    eval io.out[int][g];
}
