// ffi_mixed.sig — extern calls mixed with Sigma's own machinery: from a
// store op body (mangled-label context) and from an internal Sigma func,
// alongside plain internal function calls.
extern func[puts(s[ptr])] return[int];
extern func[fflush(stream[ptr])] return[int];
extern func[strlen(s[ptr])] return[int];
extern func[malloc(n[int])] return[ptr];
extern func[snprintf(buf[ptr], n[int], fmt[ptr])] return[int];

store[printer] {
    declare op[show(txt[ptr])] {
        eval puts[txt];
    };
}

declare func[greet(nm[ptr])] return[int] {
    expr[buf] = malloc[64] ;
    expr[r] = snprintf[buf, 64, "hello %s (%d)", nm, strlen[nm]] ;
    eval puts[buf];
    return 0;
}

declare func[main()] return[int] {
    // extern called from a store op body
    eval printer.show["store-op puts"];
    // extern called from an internal Sigma func that returns an int
    expr[z] = greet["sigma"] ;
    eval fflush[0];
    return 42;
}
