// test_should_fail_func_ptr_field_arg_count.sig — E008 on store-field calls
//
// Calls through func-typed store fields are checked like any other indirect
// call: registry[handler][5] passes one arg to a two-arg signature.
// expect-error: 1 error[S008]

use[std.io];

store[registry] {
    func[str, int] return[int] [handler];
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[main()] return[void] {
    op set[registry[handler]] = addr[add];
    expr[r1] = registry[handler][5];
    op io.out[int][r1];
}
