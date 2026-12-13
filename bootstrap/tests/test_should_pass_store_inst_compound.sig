// test_should_pass_store_inst_compound.sig — compound update operators in
// store-instance field initializers (point[x += 1]).
//
// The instance struct is zero-initialized before any field is applied, so a
// compound entry reads the slot's starting value (0) and writes back the
// updated value — one slot per initializer entry, filled left to right:
//
//   p1 = point[x += 1, y = 10, y += 5]      -> [1, 10, 5]
//   p2 = point[x = 15, x &= ~1, x |= 32, x ^= 15]
//                                            -> [15, 0, 32, 15]
//   p3 = point[x = 3, x <<= 4, x >>= 1]     -> [3, 0, 0]
//   p4 = point[x = 100, x -= 40]            -> [100, -40]  (slot1 starts at 0)
//
// Expected output: "1,10,5,15,0,32,15,3,0,0,100,-40"
// expect-out-raw: 1,10,5,15,0,32,15,3,0,0,100,-40

use[std.io];

store[point] {
    var[x];
    var[y];
}

declare func[main] {
    expr[p1] = point[x += 1, y = 10, y += 5];
    expr[p2] = point[x = 15, x &= ~1, x |= 32, x ^= 15];
    expr[p3] = point[x = 3, x <<= 4, x >>= 1];
    expr[p4] = point[x = 100, x -= 40];

    expr[a] = qword[p1];       // 1
    expr[b] = qword[p1 + 8];   // 10
    expr[c] = qword[p1 + 16];  // 5
    expr[d] = qword[p2];       // 15
    expr[e] = qword[p2 + 8];   // 0
    expr[f] = qword[p2 + 16];  // 32
    expr[g] = qword[p2 + 24];  // 15
    expr[h] = qword[p3];       // 3
    expr[i] = qword[p3 + 8];   // 0
    expr[j] = qword[p3 + 16];  // 0
    expr[k] = qword[p4];       // 100
    expr[l] = qword[p4 + 8];   // -40

    eval io.out[int][a]; eval io.out[str][","];
    eval io.out[int][b]; eval io.out[str][","];
    eval io.out[int][c]; eval io.out[str][","];
    eval io.out[int][d]; eval io.out[str][","];
    eval io.out[int][e]; eval io.out[str][","];
    eval io.out[int][f]; eval io.out[str][","];
    eval io.out[int][g]; eval io.out[str][","];
    eval io.out[int][h]; eval io.out[str][","];
    eval io.out[int][i]; eval io.out[str][","];
    eval io.out[int][j]; eval io.out[str][","];
    eval io.out[int][k]; eval io.out[str][","];
    eval io.out[int][l];
}
