// test_should_fail_store_inst_compound_value_str.sig — compound value type
// A compound update with a str value (i += "x") requires a numeric value too
// (E004), matching sem_op_set_compound_check for op set[...] statements.
// expect-error: 1 error[S004]

use[std.io];

store[rec] {
    int[i];
}

declare func[main]() return[void] {
    expr[r] = rec[i = 1, i += "x"];
}
