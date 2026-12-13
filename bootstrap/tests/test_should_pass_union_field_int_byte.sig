// test_should_pass_union_field_int_byte.sig — int truncates into byte|null unions
// An int value is accepted by a union field with a byte branch (byte|null)
// exactly like a plain byte field, at both the store-op-body site
// (op set[val] = 65) and the store-instance site (expr[r] = rec[i = 66]).
// Values are observed via raw qword reads (qword[addr[val]], qword[r]) since a
// byte|null read typed as a union doesn't match an int destination.
//
// Expected output: "65,66"
// expect-out-raw: 65,66

use[std.io];

store[bag] {
    byte | null [val];
    var[o1];
    var[o2];

    declare op[run()] {
        op set[val] = 65;              // int -> byte|null (op-body site)
        expr[r] = rec[i = 66];         // int -> byte|null (instance site)
        op set[o1] = qword[addr[val]];
        op set[o2] = qword[r];
    };
}

store[rec] {
    byte | null [i];
}

declare func[main]() return[void] {
    eval bag.run[];
    expr[k] = bag[o1];
    eval io.out[int][k];
    eval io.out[str][","];
    expr[k] = bag[o2];
    eval io.out[int][k];
}
