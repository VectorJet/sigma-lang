// test_should_pass_union_field_byte_value.sig — byte widens into int|null unions
// A byte value (a vec[byte] element) widens into a union-typed store field with
// an int branch — int|null accepts byte exactly like a plain int field — at both
// the store-op-body site (op set[val] = b) and the store-instance site
// (expr[r] = rec[i = kb[1]]).
//
// Expected output: "65,7"
// expect-out-raw: 65,7

use[std.io];

store[bag] {
    int | null [val];
    vec[byte][kb] size[8];
    var[o1];
    var[o2];

    declare op[init()] {
        op set[kb[0]] = 65;
        op set[kb[1]] = 7;
    };

    declare op[run()] {
        expr[b] = kb[0];               // b is byte
        op set[val] = b;               // byte -> int|null (op-body site)
        expr[r] = rec[i = kb[1]];      // byte -> int|null (instance site)
        op set[o1] = val;
        op set[o2] = qword[r];
    };
}

store[rec] {
    int | null [i];
}

declare func[main]() return[void] {
    eval bag.init[];
    eval bag.run[];
    expr[k] = bag[o1];                 // 65 (op-body widening)
    eval io.out[int][k];
    eval io.out[str][","];
    expr[k] = bag[o2];                 // 7 (instance widening)
    eval io.out[int][k];
}
