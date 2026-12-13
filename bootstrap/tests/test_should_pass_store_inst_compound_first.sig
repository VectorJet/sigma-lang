// test_should_pass_store_inst_compound_first.sig — first-field compound ops
// A store instance whose FIRST field uses a compound op is now recognized as a
// store instance (previously only =, +=, -= were detected at the first-field
// position; &=, |=, ^=, <<=, >>= fell through to member-access parsing and
// errored on the compound token). Slots start at 0, so a first-field compound
// reads 0 and writes back the updated value:
//
//   p1 = point[x |= 8]           -> [8]
//   p2 = point[x &= ~1]          -> [0]    (0 & ~1)
//   p3 = point[x ^= 5]           -> [5]
//   p4 = point[x <<= 4]          -> [0]    (0 << 4)
//   p5 = point[x >>= 2]          -> [0]    (0 >> 2)
//   p6 = point[x = 64, y |= 16]  -> [64, 16]  (mix: plain first + |= second)
//
// Expected output: "8,0,5,0,0,64,16"
// expect-out-raw: 8,0,5,0,0,64,16

use[std.io];

store[point] {
    var[x];
    var[y];
}

declare func[main] {
    expr[p1] = point[x |= 8];
    expr[p2] = point[x &= ~1];
    expr[p3] = point[x ^= 5];
    expr[p4] = point[x <<= 4];
    expr[p5] = point[x >>= 2];
    expr[p6] = point[x = 64, y |= 16];

    expr[a] = qword[p1];
    expr[b] = qword[p2];
    expr[c] = qword[p3];
    expr[d] = qword[p4];
    expr[e] = qword[p5];
    expr[f] = qword[p6];
    expr[g] = qword[p6 + 8];

    eval io.out[int][a]; eval io.out[str][","];
    eval io.out[int][b]; eval io.out[str][","];
    eval io.out[int][c]; eval io.out[str][","];
    eval io.out[int][d]; eval io.out[str][","];
    eval io.out[int][e]; eval io.out[str][","];
    eval io.out[int][f]; eval io.out[str][","];
    eval io.out[int][g];
}
