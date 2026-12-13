/* Generate sigc/zork_ids.inc (NASM equ block) from zork_error_handlers.h.
 *
 * Scans the header for enum rows of the form
 *
 *     ZK_<NAME> = <NUMBER>,
 *
 * and emits one NASM `equ` per row. This kills the equ<->#define drift: the
 * error-kind constants the *.s files need are derived from the exact same
 * enumerators the C registry uses. NAME may contain underscores (ZK_EXP_*,
 * ZK_PHASE_*); the trailing comma is optional. Comment lines merely quoting
 * a ZK_* name don't match (they don't start with ZK_ after the leading
 * whitespace).
 *
 * usage: gen_zork_ids sigc/zork_error_handlers.h [output.inc]
 * With no output path, writes to stdout.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const char *header_text =
    "; zork_ids.inc — GENERATED from sigc/zork_error_handlers.h by\n"
    "; tools/gen_zork_ids.c. Do not edit by hand; rebuild via build.sh.\n"
    ";\n"
    "; Phase-namespaced error codes (trailing number keeps the documented\n"
    "; E-code mapping 1:1): P### parser, S### semantic, C### codegen,\n"
    "; L### lexer, D### driver/splicer, W0## warnings.\n"
    "\n";

static int is_name(int c) { return (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_'; }
static int is_ws(int c) { return c == ' ' || c == '\t' || c == '\r' || c == '\f' || c == '\v'; }

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: gen_zork_ids sigc/zork_error_handlers.h [output.inc]\n");
        return 2;
    }
    FILE *in = fopen(argv[1], "r");
    if (!in) { perror(argv[1]); return 1; }
    size_t cap = 1 << 14, n = 0;
    char *out = malloc(cap);
    int rows = 0;
    char line[4096];
    while (fgets(line, sizeof line, in)) {
        char *p = line;
        while (is_ws((unsigned char)*p)) p++;
        if (strncmp(p, "ZK_", 3)) continue;
        char *name = p += 3;
        while (is_name((unsigned char)*p)) p++;
        char *nend = p;
        if (nend == name) continue;
        while (is_ws((unsigned char)*p)) p++;
        if (*p++ != '=') continue;
        while (is_ws((unsigned char)*p)) p++;
        char *num = p;
        while (*p >= '0' && *p <= '9') p++;
        if (p == num) continue;
        char row[4200];
        int k = snprintf(row, sizeof row, "ZK_%.*s equ %.*s\n",
                         (int)(nend - name), name, (int)(p - num), num);
        if (n + k > cap) out = realloc(out, cap = (cap + k) * 2);
        memcpy(out + n, row, k);
        n += k;
        rows++;
    }
    fclose(in);
    if (!rows) {
        fprintf(stderr, "gen_zork_ids: no ZK_<NAME> = <NUMBER> rows found in %s\n", argv[1]);
        return 1;
    }
    FILE *f = argc > 2 ? fopen(argv[2], "w") : stdout;
    if (!f) { perror(argv[2]); return 1; }
    fputs(header_text, f);
    fwrite(out, 1, n, f);
    return fclose(f) ? 1 : 0;
}
