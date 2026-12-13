/*
 * sigc/toml.c — minimal SIGMA.toml configuration reader (no libc)
 * ─────────────────────────────────────────────────────────────────────
 *
 * SIGMA.toml is an optional project configuration file that anchors
 * use[...] resolution to a project root, making builds independent of the
 * working directory:
 *
 *     # SIGMA.toml
 *     [sigma]
 *     root = "src"     # every use[a.b] resolves as <root>/a/b.sig
 *
 * Discovery walks UP from the current working directory (like Cargo):
 * the first SIGMA.toml in CWD, .., ../.., ... wins. The root value is
 * resolved against the directory that CONTAINS SIGMA.toml, so sigc can be
 * invoked from any subdirectory of the project. std/ is not special here:
 * with a project root, use[std.io] simply resolves to <root>/std/io.sig.
 *
 * Supported TOML subset: comments (#), table headers ([name]), and
 * `key = value` pairs with quoted ("...") or bare values. Only the
 * [sigma] table is read; a missing root key defaults to "." (the
 * directory containing SIGMA.toml).
 *
 * External API (called from main.s via C calling convention):
 *   int sigma_toml_root(char *prefix_out, unsigned long cap)
 *     — returns 1 when a SIGMA.toml was found, writing the absolute root
 *       prefix ("<toml_dir>/<root>/", trailing '/') into prefix_out;
 *       returns 0 when none was found (prefix_out untouched).
 */

#include "zork_helpers.h"

/* ── static working buffers (BSS) ─────────────────────────────────────── */
static char g_dir[512];     /* current candidate directory (absolute)    */
static char g_path[576];    /* "<dir>/SIGMA.toml" candidate path         */
static char g_fbuf[4096];   /* file contents                             */
static char g_root[256];    /* root value from [sigma]                   */

/* ── tiny string helpers (no libc) ────────────────────────────────────── */
static int is_space(char c) {
    return c == ' ' || c == '\t' || c == '\r' || c == '\n';
}

static long str_len(const char *s) {
    long n = 0;
    while (s[n]) n++;
    return n;
}

static int str_eq(const char *a, const char *b) {
    while (*a && *a == *b) { a++; b++; }
    return *a == *b;
}

/* Strip trailing slashes (never the leading one of a bare "/"). */
static void strip_trailing_slash(char *s) {
    long n = str_len(s);
    while (n > 1 && s[n - 1] == '/') { s[n - 1] = 0; n--; }
}

/* Index of the last '/' in s, or -1. */
static long last_slash(const char *s) {
    long i = str_len(s) - 1;
    for (; i >= 0; i--) {
        if (s[i] == '/') return i;
    }
    return -1;
}

/* ── parser: pull `root = "..."` out of the [sigma] table ─────────────── */
static void parse_toml(const char *buf, long len) {
    long in_sigma = 0;
    long i = 0;
    g_root[0] = 0;
    while (i < len) {
        if (buf[i] == '\n' || buf[i] == '\r') { i++; continue; }
        while (i < len && (buf[i] == ' ' || buf[i] == '\t')) i++;
        if (i >= len || buf[i] == '\n' || buf[i] == '\r') continue;
        if (buf[i] == '#') {                     /* comment to EOL */
            while (i < len && buf[i] != '\n') i++;
            continue;
        }
        if (buf[i] == '[') {                     /* table header */
            i++;
            char sec[64];
            long sl = 0;
            while (i < len && buf[i] != ']' && sl < 63) sec[sl++] = buf[i++];
            while (i < len && buf[i] != ']') i++; /* skip overlong names */
            if (i < len) i++;                    /* skip ']' */
            sec[sl] = 0;
            long a = 0, b = sl - 1;
            while (a < sl && (sec[a] == ' ' || sec[a] == '\t')) a++;
            while (b >= a && (sec[b] == ' ' || sec[b] == '\t')) b--;
            sec[b + 1] = 0;
            in_sigma = str_eq(sec + a, "sigma");
            continue;
        }
        if (in_sigma) {                          /* key = value */
            char key[64];
            long kl = 0;
            while (i < len && buf[i] != '=' && buf[i] != '\n' && kl < 63) {
                if (buf[i] != ' ' && buf[i] != '\t') key[kl++] = buf[i];
                i++;
            }
            key[kl] = 0;
            while (i < len && buf[i] != '=' && buf[i] != '\n') i++;
            if (i >= len || buf[i] != '=') {
                while (i < len && buf[i] != '\n') i++;
                continue;
            }
            i++;                                 /* skip '=' */
            while (i < len && (buf[i] == ' ' || buf[i] == '\t')) i++;
            if (str_eq(key, "root")) {
                long rl = 0;
                if (i < len && buf[i] == '"') {  /* quoted value */
                    i++;
                    while (i < len && buf[i] != '"' && rl < 255)
                        g_root[rl++] = buf[i++];
                } else {                         /* bare value */
                    while (i < len && buf[i] != '\n' && buf[i] != '#' &&
                           !is_space(buf[i]) && rl < 255)
                        g_root[rl++] = buf[i++];
                }
                g_root[rl] = 0;
                break;
            }
            while (i < len && buf[i] != '\n') i++;
            continue;
        }
        while (i < len && buf[i] != '\n') i++;   /* other tables: skip */
    }
}

/* ── main entry ───────────────────────────────────────────────────────── */
int sigma_toml_root(char *prefix_out, unsigned long cap) {
    long cwd_len = zork_getcwd(g_dir, sizeof g_dir);
    if (cwd_len <= 0) return 0;
    g_dir[cwd_len] = 0;

    int depth;
    for (depth = 0; depth < 12; depth++) {
        /* Candidate path: <dir>/SIGMA.toml */
        long dl = str_len(g_dir);
        if (dl + 12 >= (long)sizeof g_path) return 0;
        long k = 0;
        for (long j = 0; j < dl; j++) g_path[k++] = g_dir[j];
        g_path[k++] = '/';
        const char *fn = "SIGMA.toml";
        for (long j = 0; fn[j]; j++) g_path[k++] = fn[j];
        g_path[k] = 0;

        long fd = zork_open(g_path, 0, 0);       /* O_RDONLY */
        if (fd >= 0) {
            long n = zork_read(fd, g_fbuf, sizeof g_fbuf - 1);
            zork_close(fd);
            if (n < 0) n = 0;
            g_fbuf[n] = 0;
            parse_toml(g_fbuf, n);
            if (g_root[0] == 0) {                /* default: toml's dir */
                g_root[0] = '.';
                g_root[1] = 0;
            }
            strip_trailing_slash(g_root);
            strip_trailing_slash(g_dir);

            /* Compose the absolute prefix. */
            long p = 0;
            if (g_root[0] == '/') {              /* absolute root */
                for (long j = 0; g_root[j] && p < (long)cap - 1; j++)
                    prefix_out[p++] = g_root[j];
            } else {                             /* relative to toml's dir */
                for (long j = 0; g_dir[j] && p < (long)cap - 1; j++)
                    prefix_out[p++] = g_dir[j];
                prefix_out[p++] = '/';
                if (!(g_root[0] == '.' && g_root[1] == 0)) {
                    for (long j = 0; g_root[j] && p < (long)cap - 1; j++)
                        prefix_out[p++] = g_root[j];
                }
            }
            /* Keep p strictly below cap: the final NUL must stay in bounds. */
            if (p > 0 && p < (long)cap && prefix_out[p - 1] != '/') prefix_out[p++] = '/';
            if (p < (long)cap) prefix_out[p] = 0;
            return 1;
        }
        /* Not found here: move one directory level up. */
        long sl = last_slash(g_dir);
        if (sl <= 0) return 0;                   /* filesystem root */
        g_dir[sl] = 0;
    }
    return 0;
}
