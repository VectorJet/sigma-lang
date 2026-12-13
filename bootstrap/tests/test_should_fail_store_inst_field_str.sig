// test_should_fail_store_inst_field_str.sig — store-instance field type check
// A plain '=' initializer with a str value into an explicitly int-typed field
// is a type mismatch (E011), matching store-op-body op set[x] = v checks.
// expect-error: 1 error[S011]

use[std.io];

store[rec] {
    int[i];
    str[s];
}

declare func[main]() return[void] {
    expr[r] = rec[i = "hello"];
}
