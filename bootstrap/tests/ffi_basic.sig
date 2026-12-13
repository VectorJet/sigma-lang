// test_ffi_basic.sig — basic C ABI / FFI through `extern func` declarations.
// Exercises: return values in expressions, pointer args, SSE alignment
// (snprintf would crash on misalignment), and a >6-arg SysV call whose
// args 6+ spill to the stack in right-to-left order.
extern func[puts(s[ptr])] return[int];
extern func[strlen(s[ptr])] return[int];
extern func[malloc(n[int])] return[ptr];
extern func[free(p[ptr])] return[void];
extern func[fflush(stream[ptr])] return[int];
extern func[snprintf(buf[ptr], n[int], fmt[ptr])] return[int];
extern func[test8(a[int], b[int], c[int], d[int], e[int], f[int], g[int], h[int])] return[int];

declare func[main()] return[int] {
    // 1) strlen return value used in an expression
    expr[len] = strlen["hello"] ;
    expr[buf] = malloc[64] ;
    expr[r] = snprintf[buf, 64, "strlen(hello) = %d", len] ;
    eval puts[buf];

    // 2) pointer return (malloc) flows through registers; free it.
    //    Non-null check keeps the output deterministic (no addresses).
    expr[p] = malloc[1024] ;
    expr[r] = snprintf[buf, 64, "malloc null? %d", p == 0] ;
    eval puts[buf];
    eval free[p];

    // 3) snprintf with 4 args — alignment + al=0 (SSE movaps path)
    expr[r] = snprintf[buf, 64, "%d %d %d", 111, 222, 333] ;
    eval puts[buf];

    // 4) 8-arg call: args 6,7 on the stack in SysV order (1+..+8 = 36)
    expr[s] = test8[1, 2, 3, 4, 5, 6, 7, 8] ;
    expr[r] = snprintf[buf, 64, "test8 = %d", s] ;
    eval puts[buf];

    // libc stdout is fully buffered when piped; flush before the raw
    // _start syscall exit (which never runs libc's exit/cleanup).
    eval fflush[0];
    return 42;
}
