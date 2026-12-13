/* Seed emitter for the bootstrap: seed/<module>.sig -> <module>.s without
 * a built sigc.
 *
 * The frozen assembly seed (seed/{main,lexer,parser,semantic,codegen}.sig)
 * is pure top-level `declare op[name] = @asm { ... };` files. For that
 * subset, `sigc --object` emission is a fixed framing around the verbatim
 * bodies:
 *
 *   section .bss
 *   global <op1>
 *   ...
 *   global <opN>
 *   section .text
 *   <op1>:
 *   <body1 with `//` -> `; `>
 *   ...
 *   <opN>:
 *   <bodyN with `//` -> `; `>
 *
 * (every body ends in a bare `ret`, so sigc appends none). This tool
 * reproduces that text exactly, so a fresh tree — no build/sigc yet — can
 * assemble the stage0 sigc (build/seed/sigc) from the seed sources. build.sh
 * then compiles the ported sigc/<module>.sig rewrites with it.
 *
 * usage: sig_seed <in.sig> <out.s>
 */
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct { const char *name; size_t nlen; const char *body; size_t blen; } Op;

static char *slurp(const char *path, size_t *len) {
    FILE *f = fopen(path, "rb");
    if (!f) { perror(path); exit(1); }
    size_t cap = 1 << 16, n = 0, r;
    char *b = malloc(cap + 1);
    while ((r = fread(b + n, 1, cap - n, f)) > 0) {
        n += r;
        if (n == cap) b = realloc(b, (cap *= 2) + 1);
    }
    fclose(f);
    b[n] = 0;
    *len = n;
    return b;
}

static int is_word(int c) { return isalnum(c) || c == '_'; }

/* the first "\n};" at or after p that ends a line, or NULL */
static const char *find_end(const char *p, const char *end) {
    for (; p + 3 <= end; p++)
        if (p[0] == '\n' && p[1] == '}' && p[2] == ';' && (p + 3 == end || p[3] == '\n'))
            return p;
    return NULL;
}

int main(int argc, char **argv) {
    if (argc != 3) { fprintf(stderr, "usage: sig_seed <in.sig> <out.s>\n"); return 2; }
    size_t len;
    const char *src = slurp(argv[1], &len), *end = src + len;
    static const char head[] = "declare op[", mid[] = "] = @asm {\n";
    size_t nops = 0, cap = 256;
    Op *ops = malloc(cap * sizeof *ops);
    /* re.findall(r'^declare op\[(\w+)\] = @asm \{\n(.*?)\n\};$', M|S) */
    const char *p = src;
    while (p < end) {
        if (p == src || p[-1] == '\n') {
            const char *q = p;
            if ((size_t)(end - q) >= sizeof head - 1 && !memcmp(q, head, sizeof head - 1)) {
                q += sizeof head - 1;
                const char *name = q;
                while (q < end && is_word((unsigned char)*q)) q++;
                size_t nlen = q - name;
                if (nlen && (size_t)(end - q) >= sizeof mid - 1 && !memcmp(q, mid, sizeof mid - 1)) {
                    const char *body = q + sizeof mid - 1;
                    const char *e = find_end(body, end);
                    if (e) {
                        if (nops == cap) ops = realloc(ops, (cap *= 2) * sizeof *ops);
                        ops[nops++] = (Op){name, nlen, body, (size_t)(e - body)};
                        p = e + 3;
                        continue;
                    }
                }
            }
        }
        p++;
    }
    if (!nops) { fprintf(stderr, "%s: no top-level @asm ops\n", argv[1]); return 1; }
    for (size_t i = 0; i < nops; i++) {
        /* the last non-blank line, stripped, must be `ret` */
        const char *b = ops[i].body, *e = b + ops[i].blen;
        int ok = 0;
        while (e > b) {
            const char *ls = e;
            while (ls > b && ls[-1] != '\n') ls--;
            const char *s = ls, *t = e;
            while (s < t && isspace((unsigned char)*s)) s++;
            while (t > s && isspace((unsigned char)t[-1])) t--;
            if (s < t) { ok = t - s == 3 && !memcmp(s, "ret", 3); break; }
            e = ls > b ? ls - 1 : b;
        }
        if (!ok) {
            fprintf(stderr, "%s: op %.*s does not end in a bare ret\n",
                    argv[1], (int)ops[i].nlen, ops[i].name);
            return 1;
        }
    }
    FILE *out = fopen(argv[2], "wb");
    if (!out) { perror(argv[2]); return 1; }
    fputs("section .bss\n", out);
    for (size_t i = 0; i < nops; i++)
        fprintf(out, "global %.*s\n", (int)ops[i].nlen, ops[i].name);
    fputs("section .text\n", out);
    for (size_t i = 0; i < nops; i++) {
        fprintf(out, "%.*s:\n", (int)ops[i].nlen, ops[i].name);
        const char *b = ops[i].body, *e = b + ops[i].blen;
        while (b < e) {
            if (b + 1 < e && b[0] == '/' && b[1] == '/') { fputs("; ", out); b += 2; }
            else fputc(*b++, out);
        }
        fputc('\n', out);
    }
    return fclose(out) ? 1 : 0;
}
