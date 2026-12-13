// test_should_fail_func_ptr_field_arg_type.sig — E007 on store-field calls
//
// Calls through func-typed store fields are type-checked like any other
// indirect call: a str passed where the signature expects int is E007.
// expect-error: 1 error[S007]

use[std.io];

store[registry] {
    func[int, int] return[int] [handler];
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[main()] return[void] {
    op set[registry[handler]] = addr[add];
    expr[r1] = registry[handler]["hello", 5];
    op io.out[int][r1];
}
