/* lexbench — time one lex_file() call on a file, linked against a lexer.o.
 *
 *   x86_64-linux-gnu-gcc -O2 -static -o build/lexbench tools/bench/lexbench.c <lexer.o>
 *   build/lexbench <file.sig>   -> prints "<ns> <token_count> <checksum>"
 *
 * str_buf_pos is never reset by lex_file (the use[] splice appends), so one
 * process lexes once; tools/bench/lexbench.sh repeats processes and keeps
 * the minimum. The checksum (FNV over every token's 24 bytes, with string
 * values hashed by content) lets two lexer.o builds be compared for
 * identical token streams. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

/* sigc/lexer.sig: lex_file(src, len) -> token count; lex_tokens() -> the
 * token array. (The seed's lexer.o returned both from lex_file, in rax and
 * rdx, so it no longer links here.) */
struct lexres { uint8_t *toks; uint64_t count; };
extern uint64_t lex_file(const char *src, uint64_t len);
extern uint8_t *lex_tokens(void);
/* Sigma code is not SysV: it clobbers rbx (and may use r12-r15). Call it
 * through stubs that save them. */
uint64_t lex_file_sysv(const char *src, uint64_t len);
uint8_t *lex_tokens_sysv(void);
__asm__(".globl lex_file_sysv\nlex_file_sysv:\n"
        "push %rbx\npush %rbp\npush %r12\npush %r13\npush %r14\npush %r15\n"
        "sub $8, %rsp\ncall lex_file\nadd $8, %rsp\n"
        "pop %r15\npop %r14\npop %r13\npop %r12\npop %rbp\npop %rbx\nret\n"
        ".globl lex_tokens_sysv\nlex_tokens_sysv:\n"
        "push %rbx\npush %rbp\npush %r12\npush %r13\npush %r14\npush %r15\n"
        "sub $8, %rsp\ncall lex_tokens\nadd $8, %rsp\n"
        "pop %r15\npop %r14\npop %r13\npop %r12\npop %rbp\npop %rbx\nret\n");
extern uint8_t lex_overflow;
extern int64_t lex_err_kind, lex_err_line, lex_err_col;

/* Symbols the lexer's neighbours would provide are not needed: lexer.o
 * only references its own data. */

int main(int argc, char **argv) {
    if (argc < 2) { fprintf(stderr, "usage: lexbench <file>\n"); return 2; }
    FILE *f = fopen(argv[1], "rb");
    if (!f) { perror(argv[1]); return 2; }
    fseek(f, 0, SEEK_END);
    long n = ftell(f);
    fseek(f, 0, SEEK_SET);
    char *buf = malloc(n + 1);
    if (fread(buf, 1, n, f) != (size_t)n) return 2;
    buf[n] = 0;
    struct timespec a, b;
    clock_gettime(CLOCK_MONOTONIC, &a);
    struct lexres r;
    r.count = lex_file_sysv(buf, n);
    clock_gettime(CLOCK_MONOTONIC, &b);
    r.toks = lex_tokens_sysv();
    uint64_t h = 1469598103934665603ULL;
    for (uint64_t i = 0; i < r.count; i++) {
        uint8_t *t = r.toks + i * 24;
        uint32_t type; memcpy(&type, t, 4);
        for (int k = 0; k < 16; k++) { h ^= t[k]; h *= 1099511628211ULL; }
        uint64_t val; memcpy(&val, t + 16, 8);
        uint32_t len; memcpy(&len, t + 12, 4);
        if (type == 3) {            /* TT_STRING: hash decoded bytes */
            for (uint32_t k = 0; k < len; k++) { h ^= ((uint8_t *)val)[k]; h *= 1099511628211ULL; }
        } else if (type == 1 || type == 254 || type == 0) {
            for (int k = 0; k < 8; k++) { h ^= (val >> (8 * k)) & 0xff; h *= 1099511628211ULL; }
        } else {                    /* pointer into src: hash the offset */
            uint64_t off = val - (uint64_t)buf;
            for (int k = 0; k < 8; k++) { h ^= (off >> (8 * k)) & 0xff; h *= 1099511628211ULL; }
        }
    }
    if (getenv("LEXDUMP")) {
        for (uint64_t i = 0; i < r.count; i++) {
            uint8_t *t = r.toks + i * 24;
            uint32_t ty, ln, co, le; uint64_t v;
            memcpy(&ty, t, 4); memcpy(&ln, t + 4, 4); memcpy(&co, t + 8, 4);
            memcpy(&le, t + 12, 4); memcpy(&v, t + 16, 8);
            if (ty == 3) printf("%u %u:%u len=%u str\n", ty, ln, co, le);
            else if (ty == 1 || ty == 0 || ty == 254) printf("%u %u:%u len=%u v=%lu\n", ty, ln, co, le, (unsigned long)v);
            else printf("%u %u:%u len=%u off=%lu\n", ty, ln, co, le, (unsigned long)(v - (uint64_t)buf));
        }
    }
    long ns = (b.tv_sec - a.tv_sec) * 1000000000L + (b.tv_nsec - a.tv_nsec);
    printf("%ld %lu %016lx ovf=%d err=%ld@%ld:%ld\n", ns, (unsigned long)r.count,
           (unsigned long)h, lex_overflow, (long)lex_err_kind,
           (long)lex_err_line, (long)lex_err_col);
    return 0;
}
