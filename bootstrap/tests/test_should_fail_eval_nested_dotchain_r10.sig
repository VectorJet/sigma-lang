// Regression for the r10 guard in sem_check_stmt's eval arg-type loop
// (.cs_eval_arg_loop): the param type is held in r10 across
// `call sem_check_expr`, and sem_check_expr transitively clobbers r10 (via
// sem_check_func_call, whose arg loop does `mov r10, rax` without saving) when
// the argument is a function call through a store-instance func field. Here the
// eval param is str but the func-field call p.inner.cb[30, 8] leaves r10 = int
// (its last arg's type). Pre-fix the conflict check then compared int vs int,
// silently MISSING the str/int mismatch and compiling with exit 0. The push r10
// guard preserves the param type so this must report error[E007].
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

declare func[check(x[str])] return[int] {
    return 0;
}

declare func[main()] return[void] {
    expr[inn] = inner[cb = addr[add]];
    expr[p] = outer[inner = inn];
    eval check[p.inner.cb[30, 8]];  // E007: arg 1 must be str (r10 clobber would miss this)
}
