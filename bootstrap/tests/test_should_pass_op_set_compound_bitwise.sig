// test_should_pass_op_set_compound_bitwise.sig — compound bitwise updates in
// op set[...] statements (PENDING FEATURE — currently fails to compile with
// error[E001] "expected '='" because the op-set parser only accepts '=').
//
// Editor-style flag/geometry updates that should work once the feature lands:
//   flags |= 1       set bit 0   (mark dirty)
//   flags &= ~1      clear bit 0 (save)
//   flags ^= 4       toggle bit 2
//   capa <<= 1       double buffer capacity
//   capa >>= 1       halve buffer capacity
//
// Trace:
//   init: flags=0 capa=8
//   set_dirty:  flags = 0|1       -> 1   (a)
//   clear_dirty: flags = 1 & ~1   -> 0   (b)
//   toggle_bit2: flags = 0 ^ 4    -> 4   (c)
//   set_dirty:  flags = 4|1       -> 5
//   toggle_bit2: flags = 5 ^ 4    -> 1   (d)
//   double: capa = 8 << 1         -> 16  (e)
//   halve:  capa = 16 >> 1        -> 8   (f)
//
// Expected output: "1041168"
// expect-out-raw: 1041168

use[std.io];

store[ed] {
    var[flags];
    var[capa];

    declare op[init()] {
        op set[flags] = 0;
        op set[capa] = 8;
    };

    declare op[set_dirty()] {
        op set[flags] |= 1;
    };

    declare op[clear_dirty()] {
        op set[flags] &= ~1;
    };

    declare op[toggle_bit2()] {
        op set[flags] ^= 4;
    };

    declare op[double()] {
        op set[capa] <<= 1;
    };

    declare op[halve()] {
        op set[capa] >>= 1;
    };
}

declare func[main] {
    eval ed.init[];
    eval ed.set_dirty[];
    expr[a] = ed[flags];
    eval ed.clear_dirty[];
    expr[b] = ed[flags];
    eval ed.toggle_bit2[];
    expr[c] = ed[flags];
    eval ed.set_dirty[];
    eval ed.toggle_bit2[];
    expr[d] = ed[flags];
    eval ed.double[];
    expr[e] = ed[capa];
    eval ed.halve[];
    expr[f] = ed[capa];

    eval io.out[int][a];
    eval io.out[int][b];
    eval io.out[int][c];
    eval io.out[int][d];
    eval io.out[int][e];
    eval io.out[int][f];
}
