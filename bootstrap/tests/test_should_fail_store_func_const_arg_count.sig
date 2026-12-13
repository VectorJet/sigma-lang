// test_should_fail_store_func_const_arg_count.sig — E008 on store-const calls
//
// Calls through func-typed store consts are checked like any other indirect
// call: reg[cb][5] passes one arg to a two-arg signature.
// expect-error: 1 error[S008]

use[std.io];

store[reg] {
    const[func[int, int] return[int]][cb] = addr[add];
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[main()] return[void] {
    expr[r1] = reg[cb][5];
    op io.out[int][r1];
}
