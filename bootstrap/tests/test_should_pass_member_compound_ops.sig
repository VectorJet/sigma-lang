// test_should_pass_member_compound_ops.sig — compound update operators on
// vec-element / member-access targets (PENDING FEATURE — currently fails to
// compile with error[E001] "expected '='" because op-set targets only accept
// '=' and limit-step slots only accept bare identifiers).
//
// Editor-style line-table maintenance that should work once the feature lands:
//   op set[lst[i]] += 1      insert/delete byte shifts line starts
//   op set[lst[i]] |= 8      set bit 3 of a line start (flags packing)
//   op set[lst[i]] <<= 1     power-of-two line offsets
//
// Trace:
//   init: lst[0..3] = 0
//   bump[0]:  lst[0] = 0 + 1 -> 1
//   bump[0]:  lst[0] = 1 + 1 -> 2   (a)
//   setbit[1]: lst[1] = 0 | 8 -> 8  (b)
//   shift[2]: lst[2] = 0 << 1 -> 0  (c)
//
// Expected output: "280"
// expect-out-raw: 280

use[std.io];

store[ed] {
    vec[int][lst] size[4];
    var[out];

    declare op[init()] {
        expr[i] = 0;
        limit[][i < 4][i += 1] {
            op set[lst[i]] = 0;
        };
    };

    declare op[bump(i)] {
        op set[lst[i]] += 1;
    };

    declare op[setbit(i)] {
        op set[lst[i]] |= 8;
    };

    declare op[shift(i)] {
        op set[lst[i]] <<= 1;
    };

    declare op[get(i)] {
        op set[out] = lst[i];
    };
}

declare func[main] {
    eval ed.init[];
    eval ed.bump[0];
    eval ed.bump[0];
    eval ed.setbit[1];
    eval ed.shift[2];
    eval ed.get[0];
    expr[a] = ed[out];
    eval ed.get[1];
    expr[b] = ed[out];
    eval ed.get[2];
    expr[c] = ed[out];

    eval io.out[int][a];
    eval io.out[int][b];
    eval io.out[int][c];
}
