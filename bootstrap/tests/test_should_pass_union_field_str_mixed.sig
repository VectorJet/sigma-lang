// test_should_pass_union_field_str_mixed.sig — mixed unions match per branch
// A str|byte union accepts a str value via branch matching — the int->byte
// truncation intercept only applies to int values, so str values still get the
// ordinary union matching (no regression) — and an int value via the byte
// branch. The last write wins; observed via a raw qword read.
//
// Expected output: "65"
// expect-out-raw: 65

use[std.io];

store[box] {
    str | byte [v];
    var[o];

    declare op[run()] {
        op set[v] = "hi";    // str value matches the str branch
        op set[v] = 65;      // int value truncates via the byte branch
        op set[o] = qword[addr[v]];
    };
}

declare func[main]() return[void] {
    eval box.run[];
    expr[k] = box[o];
    eval io.out[int][k];
}
