// test_should_pass_member_compound_byte_field.sig — compound update ops on
// byte vec elements and on store fields accessed via store[field] brackets.
// Exercises the two member-compound codegen paths not covered by
// test_should_pass_member_compound_ops.sig (which only tests qword vec[int]
// elements): the byte RMW path (movzx/mov dl) and the .osmf_* bracket
// store-field path from outside the store.
//
// Trace:
//   init: buf[0..3] = 0, flags = 0
//   bump[0] x3: buf[0] = 0 + 1 + 1 + 1 -> 3   (a)
//   bump[1] x2: buf[1] = 0 + 1 + 1     -> 2   (b)
//   flags |= 4    -> 4   (c)
//   flags &= ~1   -> 4   (d)  (bit 0 already clear)
//   flags ^= 2    -> 6   (e)
//
// Expected output: "32446"
// expect-out-raw: 32446

use[std.io];

store[ed] {
    vec[byte][buf] size[4];
    var[flags];
    var[out];

    declare op[init()] {
        expr[i] = 0;
        limit[][i < 4][i += 1] {
            op set[buf[i]] = 0;
        };
        op set[flags] = 0;
    };

    declare op[bump(i)] {
        op set[buf[i]] += 1;
    };

    declare op[getbuf(i)] {
        op set[out] = buf[i];
    };
}

declare func[main] {
    eval ed.init[];
    eval ed.bump[0];
    eval ed.bump[0];
    eval ed.bump[0];
    eval ed.bump[1];
    eval ed.bump[1];
    eval ed.getbuf[0];
    expr[a] = ed[out];
    eval ed.getbuf[1];
    expr[b] = ed[out];

    op set[ed[flags]] |= 4;
    expr[c] = ed[flags];
    op set[ed[flags]] &= ~1;
    expr[d] = ed[flags];
    op set[ed[flags]] ^= 2;
    expr[e] = ed[flags];

    eval io.out[int][a];
    eval io.out[int][b];
    eval io.out[int][c];
    eval io.out[int][d];
    eval io.out[int][e];
}
