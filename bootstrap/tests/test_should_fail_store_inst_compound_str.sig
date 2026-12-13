// test_should_fail_store_inst_compound_str.sig — compound initializer target
// A compound update on a str-typed field (s |= 1) requires a numeric target
// (E004), matching sem_op_set_compound_check for op set[...] statements.
// expect-error: 1 error[S004]

use[std.io];

store[rec] {
    int[i];
    str[s];
}

declare func[main]() return[void] {
    expr[r] = rec[s = "a", s |= 1];
}
