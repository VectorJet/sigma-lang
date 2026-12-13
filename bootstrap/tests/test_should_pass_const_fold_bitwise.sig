// test_should_pass_const_fold_bitwise.sig — bitwise/shift expressions in
// const initializers must fold at compile time (PENDING FEATURE — currently
// the const parse path never calls zork_eval_const_expr, so a bitwise
// initializer stays an AST_BINARY node, emits a BSS slot, and is never
// runtime-initialized: reads return 0 instead of the folded value).
//
// Editor-style power-of-two constants written with shifts, exactly the
// form editor.sig would like:
//   const[int][MAXLINES] = 1 << 13;        // 8192  line-table capacity
//   const[int][FNLEN]    = (1 << 8) - 1;   // 255   filename buffer
//   const[int][MASK]     = 255 & ~15;      // 240   clear low nibble
//   const[int][FLAGS]    = 1 | 4 | 64;     // 69    packed flag bits
//   const[int][SHIFT]    = 1 << 2 << 3;    // 32    left-assoc chain
//
// Expected output: "81922552406932"
// expect-out-raw: 81922552406932

use[std.io];

const[int][MAXLINES] = 1 << 13;
const[int][FNLEN] = (1 << 8) - 1;
const[int][MASK] = 255 & ~15;
const[int][FLAGS] = 1 | 4 | 64;
const[int][SHIFT] = 1 << 2 << 3;

declare func[main] {
    expr[a] = MAXLINES;
    expr[b] = FNLEN;
    expr[c] = MASK;
    expr[d] = FLAGS;
    expr[e] = SHIFT;

    eval io.out[int][a];
    eval io.out[int][b];
    eval io.out[int][c];
    eval io.out[int][d];
    eval io.out[int][e];
}
