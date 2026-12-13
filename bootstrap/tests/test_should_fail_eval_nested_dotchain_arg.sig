// Regression for the sem_check_stmt eval arg-type loop (.cs_eval_arg_loop):
// the arg index lives in r8 across `call sem_check_expr`, and sem_check_expr
// clobbers r8 (mov r8, rcx at the .cmid_walk nested dot-chain walk) when an
// argument is a nested store-instance func-field chain like p.inner.cb. With
// r8 clobbered, `inc r8` jumps the index past the param count, the loop exits
// early, and arg 2's type mismatch ("str" vs y[int]) is silently never
// checked — the program compiled with exit 0 before the fix. Post-fix the
// second argument IS checked and this must report error[E007].
// expect-error: 1 error[S007]

use[std.io];

store[inner] {
    func[int, int] return[int] [cb];
}

store[outer] {
    var[inner];
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[check(x[int], y[int])] return[int] {
    return 0;
}

declare func[main()] return[void] {
    expr[inn] = inner[cb = addr[add]];
    expr[p] = outer[inner = inn];
    eval check[p.inner.cb[30, 8], "str"];  // E007: arg 2 must be int
}
