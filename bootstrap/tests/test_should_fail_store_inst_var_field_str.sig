// test_should_fail_store_inst_var_field_str.sig — untyped var[x] fields are int
// Untyped store fields (var[x]) register as int in the field-type table, so a
// str value in a store-instance initializer is now a type mismatch (E011),
// just like for an explicit int[x] field.
// expect-error: 1 error[S011]

use[std.io];

store[rec] {
    var[i];
}

declare func[main]() return[void] {
    expr[r] = rec[i = "hello"];
}
