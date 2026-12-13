// test_should_pass_store_inst_byte_value.sig — byte widens into int (instance site)
// A byte-typed value (a vec[byte] element read in a store op body) widens into
// an int-typed var[x] field through a store-instance initializer — exercising
// the .scsi_plain_normal widening branch (the store-op-body site is covered by
// test_should_pass_var_field_byte_value.sig).
//
// Expected output: "7"
// expect-out-raw: 7

use[std.io];

store[rec] {
    var[i];
}

store[bag] {
    vec[byte][kb] size[8];
    var[out];

    declare op[run()] {
        op set[kb[0]] = 7;
        expr[b] = kb[0];              // b is byte
        expr[r] = rec[i = b];         // byte widens into var[i] (int)
        op set[out] = qword[r];
    };
}

declare func[main]() return[void] {
    eval bag.run[];
    expr[k] = bag[out];
    eval io.out[int][k];
}
