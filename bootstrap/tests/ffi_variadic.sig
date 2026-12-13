// ffi_variadic.sig — variadic printf (multiple args through registers with
// the al=0 vector marker), a 0-arg extern (getpid), and realloc growth.
// All results are normalized to deterministic booleans/counts (no PIDs or
// addresses in the output).
extern func[printf(fmt[ptr])] return[int];
extern func[puts(s[ptr])] return[int];
extern func[fflush(stream[ptr])] return[int];
extern func[getpid()] return[int];
extern func[malloc(n[int])] return[ptr];
extern func[realloc(p[ptr], n[int])] return[ptr];
extern func[free(p[ptr])] return[void];
extern func[snprintf(buf[ptr], n[int], fmt[ptr])] return[int];

declare func[main()] return[int] {
    // variadic printf with %d + %s args (register passing, al=0 marker)
    eval printf["printf: %d %s\n", 42, "vars"] ;

    // 0-arg extern call; pid is non-zero in any running process
    expr[buf] = malloc[64] ;
    expr[r] = snprintf[buf, 64, "pid nonzero? %d", getpid[] == 0] ;
    eval puts[buf];

    // realloc growth: 16 -> 256 bytes must return a non-null block
    expr[q] = malloc[16] ;
    expr[q2] = realloc[q, 256] ;
    expr[r] = snprintf[buf, 64, "realloc ok? %d", q2 == 0] ;
    eval puts[buf];
    eval free[q2];

    eval fflush[0];
    return 42;
}
