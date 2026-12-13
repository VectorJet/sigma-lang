// test_should_fail_store_op_unary_not_str.sig
// Expected failure: bitwise NOT (~) on a str store field value inside a store
// op body must be rejected by the semantic pass (E004). The ~ operator's
// source position is threaded into the AST_UNARY_EXPR node (+24/+28) so the
// error points at the actual token instead of 0:0.
// expect-error: 1 error[S004]

use[std.io];

store[bag] {
    str[s];
    var[o];

    declare op[run()] {
        op set[o] = ~s;
    };
}

declare func[main]() return[void] {
    eval bag.run[];
}
