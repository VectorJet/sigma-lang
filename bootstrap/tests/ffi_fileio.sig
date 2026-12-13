// ffi_fileio.sig — file I/O through the C ABI (the frontend's source-reading
// path): fopen/fwrite/fclose, then reopen and fread back. Sigma string
// literals carry an implicit NUL in .data, so writing 11 bytes of
// "hello-file" also puts the terminator in the file and the read-back
// buffer is puts-safe.
extern func[puts(s[ptr])] return[int];
extern func[fflush(stream[ptr])] return[int];
extern func[fopen(path[ptr], mode[ptr])] return[ptr];
extern func[fclose(f[ptr])] return[int];
extern func[fwrite(p[ptr], sz[int], n[int], f[ptr])] return[int];
extern func[fread(p[ptr], sz[int], n[int], f[ptr])] return[int];
extern func[malloc(n[int])] return[ptr];
extern func[snprintf(buf[ptr], n[int], fmt[ptr])] return[int];

declare func[main()] return[int] {
    // write "hello-file\0" (11 bytes) to ffi_tmp.txt
    expr[f] = fopen["ffi_tmp.txt", "w"] ;
    expr[w] = fwrite["hello-file", 1, 11, f] ;
    expr[c] = fclose[f] ;

    // read it back
    expr[f] = fopen["ffi_tmp.txt", "r"] ;
    expr[buf] = malloc[64] ;
    expr[r] = fread[buf, 1, 11, f] ;
    expr[c] = fclose[f] ;
    eval puts[buf];

    // report byte counts (deterministic: 11 written, 11 read)
    expr[r] = snprintf[buf, 64, "wrote=%d read=%d", w, r] ;
    eval puts[buf];

    eval fflush[0];
    return 42;
}
