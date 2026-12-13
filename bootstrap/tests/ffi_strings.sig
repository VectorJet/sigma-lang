// ffi_strings.sig — libc string utilities through extern: strcpy/strcat,
// strlen, strcmp, strchr, memcpy. Pointers flow through registers and the
// returned pointers feed straight into snprintf/puts.
extern func[puts(s[ptr])] return[int];
extern func[fflush(stream[ptr])] return[int];
extern func[strlen(s[ptr])] return[int];
extern func[strcmp(a[ptr], b[ptr])] return[int];
extern func[strcpy(dst[ptr], src[ptr])] return[ptr];
extern func[strcat(dst[ptr], src[ptr])] return[ptr];
extern func[strchr(s[ptr], c[int])] return[ptr];
extern func[memcpy(dst[ptr], src[ptr], n[int])] return[ptr];
extern func[malloc(n[int])] return[ptr];
extern func[snprintf(buf[ptr], n[int], fmt[ptr])] return[int];

declare func[main()] return[int] {
    expr[dst] = malloc[64] ;
    expr[buf] = malloc[64] ;

    // strcpy + strcat -> "abcdef", strlen 6, strcmp equal -> 0
    expr[r] = strcpy[dst, "abc"] ;
    expr[r] = strcat[dst, "def"] ;
    expr[r] = snprintf[buf, 64, "dst=%s len=%d cmp=%d", dst, strlen[dst], strcmp["abc", "abc"]] ;
    eval puts[buf];

    // strchr("hello", 'l') -> pointer to first 'l' -> prints "llo"
    expr[r] = snprintf[buf, 64, "%s", strchr["hello", 108]] ;
    eval puts[buf];

    // memcpy("xyz" into a fresh buffer)
    expr[d2] = malloc[16] ;
    expr[r] = memcpy[d2, "xyz", 4] ;
    eval puts[d2];

    eval fflush[0];
    return 42;
}
