/* ═══════════════════════════════════════════════════════════════════════════
 * test_mode.c — `sigc test` batch test driver
 *
 * Usage:  sigc test [<dir>] [-j N] [--keep]
 *
 * The compiler proper is a single-threaded, single-file pipeline, so batch
 * parallelism is process-level: this driver scans <dir> (default "tests/")
 * for test_*.sig files, forks up to N workers, and each worker re-execs
 * sigc (argv[0]) on one file. Worker stderr is captured through a pipe so
 * results can be printed in file order after the pool drains. The exit
 * code is the number of files that failed (clamped to 255).
 *
 *   -j N     worker count (default: number of online CPUs)
 *   --keep   keep generated assembly in build/test_out_<n>.s instead of
 *            discarding it (default output is /dev/null)
 *
 * A list of explicit .sig files may be given instead of a directory:
 *   sigc test a.sig b.sig ...
 *
 * Grading context (in-source `//` annotations at the top of each test
 * file; no annotations = plain compile-only grading):
 *   // skip                            — not compiled/run at all
 *   // expect-error: <code>[ <text>]   — the file MUST fail to compile;
 *                     when <text> is given the stderr must include it
 *                     (case-insensitive, like the python harness)
 *   // expect-out-raw: <text>          — full pipeline: compile, assemble
 *                     (nasm), link (ld), run; stdout must equal the
 *                     decoded <text> byte-for-byte (NULs via \u0000)
 *   // stdin: <text>                   — stdin for the run step
 *   // expect-halt                     — run must exit non-zero
 * Repeatable keys append their decoded bytes verbatim (no implied
 * newline); escapes: \n \t \r \\ \" \uXXXX (one byte each).
 *
 * Freestanding: no libc — raw syscalls only (mirrors zork_helpers.h).
 * ═══════════════════════════════════════════════════════════════════════════ */

#include "zork_helpers.h"

/* ── x86-64 Linux syscall numbers ────────────────────────────────────────── */
#define SYS_FORK       57
#define SYS_EXECVE     59
#define SYS_WAIT4      61
#define SYS_PIPE2      293
#define SYS_DUP2       33
#define SYS_GETDENTS64 217
#define SYS_SCHED_GETAFFINITY 204
#define SYS_MKDIR      83
#define SYS_ALARM      37
#define SYS_EXIT       60

#define O_NONBLOCK 2048
#define DT_REG     8

#define MAX_FILES 2048
#define MAX_PATH  512
#define MAX_ERR   4096

/* ── per-file state (BSS; the binary stays small) ───────────────────────── */
static char g_paths[MAX_FILES][MAX_PATH];
static char g_errs[MAX_FILES][MAX_ERR];
static long g_err_lens[MAX_FILES];
static long g_exit_codes[MAX_FILES];
static char g_dirbuf[32768];

/* ── grading tables (basename-keyed; filled from annotations) ───────────── */
#define MAX_EF 512
#define MAX_EO 512
#define MAX_SI 128
#define MAX_HT 128
#define MAX_SK 128

static char  g_ef_name[MAX_EF][256];
static long  g_ef_code[MAX_EF];
static char  g_ef_contains[MAX_EF][256];
static long  g_ef_n;

static char  g_eo_name[MAX_EO][256];
static char  g_eo_expected[MAX_EO][8192];
static long  g_eo_len[MAX_EO];   /* explicit length (expected may hold NULs) */
static long  g_eo_n;

static char  g_si_name[MAX_SI][256];
static char  g_si_data[MAX_SI][4096];
static long  g_si_n;

static char  g_ht_name[MAX_HT][256];
static long  g_ht_n;

static char  g_sk_name[MAX_SK][256];
static long  g_sk_n;

typedef struct {
    long pid;
    long file_idx;
    long pipe_fd;
} ZChild;
static ZChild g_children[MAX_FILES];

/* ── raw syscall wrappers (x86-64, no libc) ─────────────────────────────── */
static inline long z_fork(void) {
    long ret;
    __asm__ volatile("syscall" : "=a"(ret) : "0"(SYS_FORK)
                     : "memory", "rcx", "r11");
    return ret;
}

static inline long z_execve(const char *path, char *const argv[], char *const envp[]) {
    long ret;
    __asm__ volatile("syscall" : "=a"(ret) : "0"(SYS_EXECVE),
                     "D"((long)path), "S"((long)argv), "d"((long)envp)
                     : "memory", "rcx", "r11");
    return ret;
}

static inline long z_wait4(long pid, int *status, long options, void *rusage) {
    long ret;
    register long r10 asm("r10") = (long)rusage;
    __asm__ volatile("syscall" : "=a"(ret) : "0"(SYS_WAIT4),
                     "D"(pid), "S"((long)status), "d"(options), "r"(r10)
                     : "memory", "rcx", "r11");
    return ret;
}

static inline long z_pipe2(int fds[2], long flags) {
    long ret;
    __asm__ volatile("syscall" : "=a"(ret) : "0"(SYS_PIPE2),
                     "D"((long)fds), "S"(flags)
                     : "memory", "rcx", "r11");
    return ret;
}

static inline long z_dup2(long oldfd, long newfd) {
    long ret;
    __asm__ volatile("syscall" : "=a"(ret) : "0"(SYS_DUP2),
                     "D"(oldfd), "S"(newfd)
                     : "memory", "rcx", "r11");
    return ret;
}

static inline long z_getdents64(long fd, void *buf, long count) {
    long ret;
    __asm__ volatile("syscall" : "=a"(ret) : "0"(SYS_GETDENTS64),
                     "D"(fd), "S"(buf), "d"(count)
                     : "memory", "rcx", "r11");
    return ret;
}

static inline long z_sched_getaffinity(long pid, long len, void *mask) {
    long ret;
    __asm__ volatile("syscall" : "=a"(ret) : "0"(SYS_SCHED_GETAFFINITY),
                     "D"(pid), "S"(len), "d"((long)mask)
                     : "memory", "rcx", "r11");
    return ret;
}

static inline long z_mkdir(const char *path, long mode) {
    long ret;
    __asm__ volatile("syscall" : "=a"(ret) : "0"(SYS_MKDIR),
                     "D"((long)path), "S"(mode)
                     : "memory", "rcx", "r11");
    return ret;
}

static inline long z_alarm(long seconds) {
    long ret;
    __asm__ volatile("syscall" : "=a"(ret) : "0"(SYS_ALARM), "D"(seconds)
                     : "memory", "rcx", "r11");
    return ret;
}

static inline void z_exit(long code) {
    __asm__ volatile("syscall" : : "a"(SYS_EXIT), "D"(code)
                     : "memory", "rcx", "r11");
    __builtin_unreachable();
}

/* ── small string helpers (no libc) ─────────────────────────────────────── */
static int z_strcmp(const char *a, const char *b) {
    while (*a && *a == *b) { a++; b++; }
    return (unsigned char)*a - (unsigned char)*b;
}

static int z_strncmp(const char *a, const char *b, long n) {
    long i;
    for (i = 0; i < n; i++) {
        if (a[i] != b[i]) return (unsigned char)a[i] - (unsigned char)b[i];
        if (a[i] == '\0') break;
    }
    return 0;
}

static long z_starts_with(const char *s, const char *pre) {
    return z_strncmp(s, pre, zork_strlen(pre)) == 0;
}

static long z_ends_with(const char *s, const char *suf) {
    long sl = zork_strlen(s), fl = zork_strlen(suf);
    return sl >= fl && z_strcmp(s + sl - fl, suf) == 0;
}

static void z_strcpy(char *dst, const char *src) {
    while ((*dst++ = *src++)) {}
}

static void z_strcat(char *dst, const char *src) {
    while (*dst) dst++;
    z_strcpy(dst, src);
}

static long z_parse_long(const char *s) {
    long v = 0;
    while (*s >= '0' && *s <= '9') {
        v = v * 10 + (*s - '0');
        s++;
    }
    return v;
}

static void z_itoa(char *out, long v) {
    char tmp[24];
    long i = 23;
    tmp[i] = '\0';
    if (v == 0) {
        tmp[--i] = '0';
    } else {
        while (v > 0) {
            tmp[--i] = '0' + (v % 10);
            v /= 10;
        }
    }
    z_strcpy(out, tmp + i);
}

static void z_join(char *out, const char *dir, const char *name) {
    long dl = zork_strlen(dir);
    long i;
    for (i = 0; i < dl; i++) out[i] = dir[i];
    if (dl > 0 && out[dl - 1] != '/') out[dl++] = '/';
    for (i = 0; name[i]; i++) out[dl + i] = name[i];
    out[dl + i] = '\0';
}

/* basename: the part of a path after the last '/' (or the whole string). */
static const char *z_basename(const char *p) {
    const char *b = p;
    long i;
    for (i = 0; p[i]; i++) {
        if (p[i] == '/') b = p + i + 1;
    }
    return b;
}

/* raw byte compare (NUL-safe): 0 when a[0..n) == b[0..n) */
static int z_bytes_eq(const char *a, const char *b, long n) {
    long i;
    for (i = 0; i < n; i++) {
        if ((unsigned char)a[i] != (unsigned char)b[i]) return 0;
    }
    return 1;
}

/* case-insensitive substring search (ASCII) */
static long z_contains_ci(const char *hay, const char *needle) {
    long hl = zork_strlen(hay), nl = zork_strlen(needle);
    long i, j;
    if (nl == 0) return 1;
    if (nl > hl) return 0;
    for (i = 0; i + nl <= hl; i++) {
        long ok = 1;
        for (j = 0; j < nl; j++) {
            char a = hay[i + j], b = needle[j];
            if (a >= 'A' && a <= 'Z') a = a - 'A' + 'a';
            if (b >= 'A' && b <= 'Z') b = b - 'A' + 'a';
            if (a != b) { ok = 0; break; }
        }
        if (ok) return 1;
    }
    return 0;
}

static void z_sort_paths(long n) {
    long i, j;
    for (i = 1; i < n; i++) {
        char tmp[MAX_PATH];
        z_strcpy(tmp, g_paths[i]);
        j = i;
        while (j > 0 && z_strcmp(g_paths[j - 1], tmp) > 0) {
            z_strcpy(g_paths[j], g_paths[j - 1]);
            j--;
        }
        z_strcpy(g_paths[j], tmp);
    }
}

/* ── in-source annotation parsing ─────────────────────────────────────────
 * Each test file states its grades in comment lines near the top:
 *   // skip
 *   // expect-error: <code>[ <substring rest-of-line, escaped>]
 *   // expect-halt
 *   // stdin: <bytes, escaped>
 *   // expect-out-raw: <bytes, escaped>
 * A key matches at line start after optional blanks and `//`; the value
 * is the rest of the line. Repeatable keys append their decoded bytes
 * verbatim (no implied separator), so payloads hold exact bytes — NULs
 * included, decoded from \uXXXX. Only the first ANNO_HEAD bytes of the
 * file are scanned; every file still compiles normally (the annotations
 * are just comments to the compiler proper). */

#define ANNO_HEAD 8192

/* Decode the annotation-line suffix s[0..len) and append its bytes to
 * dst[n], bounded by cap (dst stays NUL-terminated). Returns the new
 * length. Escapes: \n \t \r \\ \" give their byte, \uXXXX gives one raw
 * byte (NULs included; fewer than 4 hex digits decode what was read —
 * the generator never emits that), any other escape keeps the backslash
 * and the char. */
static long z_unappend(char *dst, long cap, long n, const char *s, long len) {
    long i = 0;
    while (i < len && n < cap - 1) {
        char c = s[i++];
        if (c != '\\') {
            dst[n++] = c;
            continue;
        }
        if (i >= len) { dst[n++] = '\\'; break; }   /* trailing lone backslash */
        char e = s[i++];
        if (e == 'n') {
            dst[n++] = '\n';
        } else if (e == 't') {
            dst[n++] = '\t';
        } else if (e == 'r') {
            dst[n++] = '\r';
        } else if (e == '"') {
            dst[n++] = '"';
        } else if (e == '\\') {
            dst[n++] = '\\';
        } else if (e == 'u') {  /* \uXXXX — up to 4 hex digits, one byte */
            long v = 0, h = 0;
            while (h < 4 && i < len) {
                char x = s[i];
                long d;
                if (x >= '0' && x <= '9')      d = x - '0';
                else if (x >= 'a' && x <= 'f') d = x - 'a' + 10;
                else if (x >= 'A' && x <= 'F') d = x - 'A' + 10;
                else break;
                v = v * 16 + d;
                i++;
                h++;
            }
            dst[n++] = (char)(v & 0xff);
        } else {  /* unknown escape: keep the backslash and the char */
            dst[n++] = '\\';
            if (n < cap - 1) dst[n++] = e;
        }
    }
    dst[n] = '\0';
    return n;
}

/* one blank after the colon (python's `\s?` — like the frontend's
 * tst_val), so a payload may itself start with blanks */
static long z_val_start(const char *buf, long p, long end) {
    if (p < end && (buf[p] == ' ' || buf[p] == '\t')) p++;
    return p;
}

/* Read one test file's annotations into the grading tables. Each file is
 * parsed once; repeatable keys extend the same entry. */
static void z_scan_annotations(const char *path) {
    long fd = zork_open(path, 0, 0);
    if (fd < 0) return;
    char buf[ANNO_HEAD];
    long n = zork_read(fd, buf, ANNO_HEAD - 1);
    zork_close(fd);
    if (n < 0) n = 0;
    buf[n] = '\0';  /* bound the prefix matches below (no libc) */
    const char *name = z_basename(path);

    long ef_i = -1, eo_i = -1, si_i = -1;
    long sk_done = 0, ht_done = 0;
    long i = 0;
    while (i < n) {
        long ln = i;
        while (ln < n && buf[ln] != '\n') ln++;
        long end = ln;
        if (end > i && buf[end - 1] == '\r') end--;  /* a CRLF line */
        long p = i;
        while (p < end && (buf[p] == ' ' || buf[p] == '\t')) p++;
        if (p + 1 < end && buf[p] == '/' && buf[p + 1] == '/') {
            p += 2;
            while (p < end && (buf[p] == ' ' || buf[p] == '\t')) p++;
            if (p >= end) {
                i = ln + 1;
                continue;
            }
            long rest = end - p;
            if (z_starts_with(buf + p, "expect-out-raw:")) {
                if (eo_i < 0 && g_eo_n < MAX_EO) {
                    eo_i = g_eo_n++;
                    z_strcpy(g_eo_name[eo_i], name);
                    g_eo_expected[eo_i][0] = '\0';
                    g_eo_len[eo_i] = 0;
                }
                if (eo_i >= 0) {
                    long vs = z_val_start(buf, p + 15, end);
                    g_eo_len[eo_i] = z_unappend(
                        g_eo_expected[eo_i],
                        (long)sizeof g_eo_expected[eo_i],
                        g_eo_len[eo_i], buf + vs, end - vs);
                }
            } else if (z_starts_with(buf + p, "expect-error:")) {
                if (ef_i < 0 && g_ef_n < MAX_EF) {
                    ef_i = g_ef_n++;
                    z_strcpy(g_ef_name[ef_i], name);
                    g_ef_contains[ef_i][0] = '\0';
                }
                if (ef_i >= 0) {
                    long vs = p + 13;
                    while (vs < end && (buf[vs] == ' ' || buf[vs] == '\t')) vs++;
                    g_ef_code[ef_i] = z_parse_long(buf + vs);
                    while (vs < end && buf[vs] >= '0' && buf[vs] <= '9') vs++;
                    while (vs < end && (buf[vs] == ' ' || buf[vs] == '\t')) vs++;
                    g_ef_contains[ef_i][0] = '\0';
                    z_unappend(g_ef_contains[ef_i],
                               (long)sizeof g_ef_contains[ef_i], 0,
                               buf + vs, end - vs);
                }
            } else if (z_starts_with(buf + p, "stdin:")) {
                if (si_i < 0 && g_si_n < MAX_SI) {
                    si_i = g_si_n++;
                    z_strcpy(g_si_name[si_i], name);
                    g_si_data[si_i][0] = '\0';
                }
                if (si_i >= 0) {
                    long old = zork_strlen(g_si_data[si_i]);
                    long vs = z_val_start(buf, p + 6, end);
                    long nlen = z_unappend(g_si_data[si_i],
                                           (long)sizeof g_si_data[si_i], old,
                                           buf + vs, end - vs);
                    long k;
                    for (k = old; k < nlen; k++) {
                        if (g_si_data[si_i][k] == '\0') {
                            zork_puts(2, "sigc test: stdin annotation "
                                         "byte must not be NUL\n");
                            break;
                        }
                    }
                }
            } else if (z_starts_with(buf + p, "expect-halt")
                       && (rest == 11 || buf[p + 11] == ' '
                           || buf[p + 11] == '\t') && !ht_done) {
                ht_done = 1;
                if (g_ht_n < MAX_HT) {
                    z_strcpy(g_ht_name[g_ht_n], name);
                    g_ht_n++;
                }
            } else if (z_starts_with(buf + p, "skip")
                       && (rest == 4 || buf[p + 4] == ' '
                           || buf[p + 4] == '\t') && !sk_done) {
                sk_done = 1;
                if (g_sk_n < MAX_SK) {
                    z_strcpy(g_sk_name[g_sk_n], name);
                    g_sk_n++;
                }
            }
        }
        i = ln + 1;
    }
}

/* ── lookups (basename-keyed) ───────────────────────────────────────────── */
static long z_is_skip(const char *name) {
    long i;
    for (i = 0; i < g_sk_n; i++) {
        if (z_strcmp(g_sk_name[i], name) == 0) return 1;
    }
    return 0;
}

static long z_find_ef(const char *name) {
    long i;
    for (i = 0; i < g_ef_n; i++) {
        if (z_strcmp(g_ef_name[i], name) == 0) return i;
    }
    return -1;
}

static long z_find_eo(const char *name) {
    long i;
    for (i = 0; i < g_eo_n; i++) {
        if (z_strcmp(g_eo_name[i], name) == 0) return i;
    }
    return -1;
}

static const char *z_stdin_for(const char *name) {
    long i;
    for (i = 0; i < g_si_n; i++) {
        if (z_strcmp(g_si_name[i], name) == 0) return g_si_data[i];
    }
    return NULL;
}

static long z_is_halt(const char *name) {
    long i;
    for (i = 0; i < g_ht_n; i++) {
        if (z_strcmp(g_ht_name[i], name) == 0) return 1;
    }
    return 0;
}

/* ── number of online CPUs (sched_getaffinity mask, fallback 4) ─────────── */
static long z_cpu_count(void) {
    unsigned char mask[256];
    long r = z_sched_getaffinity(0, (long)sizeof mask, mask);
    if (r <= 0) return 4;
    long cnt = 0, i;
    for (i = 0; i < r; i++) {
        unsigned char b = mask[i];
        while (b) { cnt += (b & 1); b >>= 1; }
    }
    return cnt > 0 ? cnt : 1;
}

/* ── scan <dir> for test_*.sig files; returns count or -1 on error ─────── */
static long z_scan_dir(const char *dir) {
    long fd = zork_open(dir, 0, 0);
    if (fd < 0) {
        zork_puts(2, "sigc test: cannot open directory: ");
        zork_puts(2, dir);
        zork_puts(2, "\n");
        return -1;
    }
    long cnt = 0;
    long n = z_getdents64(fd, g_dirbuf, (long)sizeof g_dirbuf);
    while (n > 0) {
        long off = 0;
        while (off < n) {
            unsigned short reclen = *(unsigned short *)(g_dirbuf + off + 16);
            unsigned char  dtype  = (unsigned char)g_dirbuf[off + 18];
            char          *name   = g_dirbuf + off + 19;
            if (reclen > 0 && (dtype == DT_REG || dtype == 0)
                && z_starts_with(name, "test_") && z_ends_with(name, ".sig")
                && cnt < MAX_FILES) {
                z_join(g_paths[cnt], dir, name);
                cnt++;
            }
            off += reclen;
        }
        n = z_getdents64(fd, g_dirbuf, (long)sizeof g_dirbuf);
    }
    zork_close(fd);
    return cnt;
}

/* ── helper: find a tool (nasm / ld) among the usual locations ──────────── */
static const char *z_find_tool(const char *const *cands) {
    long i;
    for (i = 0; cands[i]; i++) {
        long fd = zork_open(cands[i], 0, 0);
        if (fd >= 0) {
            zork_close(fd);
            return cands[i];
        }
    }
    return NULL;
}

static const char *z_find_nasm(void) {
    static const char *const c[] = {
        "/usr/bin/nasm", "/usr/local/bin/nasm", "/bin/nasm", NULL
    };
    return z_find_tool(c);
}

static const char *z_find_ld(void) {
    static const char *const c[] = {
        "/usr/bin/x86_64-linux-gnu-ld", "/usr/bin/ld",
        "/usr/local/bin/ld", NULL
    };
    return z_find_tool(c);
}

/* ── child helper: run one command, wait, return its exit code ──────────── */
static long z_run_one(char *const argv[], int out_fd) {
    long pid = z_fork();
    if (pid < 0) return -1;
    if (pid == 0) {
        if (out_fd >= 0) {
            z_dup2(out_fd, 1);
            z_dup2(out_fd, 2);
        }
        z_execve(argv[0], argv, NULL);
        zork_puts(2, "sigc test: exec failed: ");
        zork_puts(2, argv[0]);
        zork_puts(2, "\n");
        z_exit(127);
    }
    int status = 0;
    z_wait4(pid, &status, 0, NULL);
    return ((status & 0x7f) == 0) ? ((status >> 8) & 0xff) : -1;
}

/* ── expected-output worker: compile → nasm → ld → run → compare ─────────
 * Runs entirely in the child; writes diagnostics to fd 2 (the capture
 * pipe); exits 0 when the file passes, 1 when it fails. */
static void z_worker_run_pipeline(const char *sigc, const char *path,
                                  const char *eo, long eo_len, long idx,
                                  const char *stdin_data, long halt) {
    char out_s[MAX_PATH], out_o[MAX_PATH], out_bin[MAX_PATH];
    char num[24];
    z_itoa(num, idx);
    z_strcpy(out_s, "build/test_out_");
    z_strcat(out_s, num);
    z_strcat(out_s, ".s");
    z_strcpy(out_o, "build/test_out_");
    z_strcat(out_o, num);
    z_strcat(out_o, ".o");
    z_strcpy(out_bin, "build/test_out_");
    z_strcat(out_bin, num);
    z_strcat(out_bin, "_run");

    /* Intermediate tool noise goes to /dev/null — only the final result
     * (fd 2, the capture pipe) is reported. */
    long devnull = zork_open("/dev/null", 0, 0);

    /* 1. compile */
    char *c1[5];
    c1[0] = (char *)sigc;
    c1[1] = (char *)path;
    c1[2] = "-o";
    c1[3] = out_s;
    c1[4] = NULL;
    long rc = z_run_one(c1, (int)devnull);
    if (rc != 0) {
        zork_puts(2, "  \xE2\x9C\x97 failed to compile (expected output)\n");
        z_exit(1);
    }

    /* 2. assemble */
    const char *nasm = z_find_nasm();
    if (!nasm) {
        zork_puts(2, "  \xE2\x9C\x97 nasm not found — cannot run expected-output test\n");
        z_exit(1);
    }
    char *c2[6];
    c2[0] = (char *)nasm;
    c2[1] = "-O1";
    c2[2] = "-f";
    c2[3] = "elf64";
    c2[4] = out_s;
    c2[5] = NULL;
    rc = z_run_one(c2, (int)devnull);
    if (rc != 0) {
        zork_puts(2, "  \xE2\x9C\x97 failed to assemble (expected output)\n");
        z_exit(1);
    }

    /* 3. link */
    const char *ld = z_find_ld();
    if (!ld) {
        zork_puts(2, "  \xE2\x9C\x97 ld not found — cannot run expected-output test\n");
        z_exit(1);
    }
    char *c3[5];
    c3[0] = (char *)ld;
    c3[1] = out_o;
    c3[2] = "-o";
    c3[3] = out_bin;
    c3[4] = NULL;
    rc = z_run_one(c3, (int)devnull);
    if (rc != 0) {
        zork_puts(2, "  \xE2\x9C\x97 failed to link (expected output)\n");
        z_exit(1);
    }

    /* 4. run with stdin (if any), capture stdout, compare */
    int fds[2];
    if (z_pipe2(fds, 0) != 0) {
        zork_puts(2, "  \xE2\x9C\x97 pipe failed\n");
        z_exit(1);
    }
    long pid = z_fork();
    if (pid < 0) {
        zork_puts(2, "  \xE2\x9C\x97 fork failed\n");
        z_exit(1);
    }
    if (pid == 0) {
        zork_close(fds[0]);
        z_dup2(fds[1], 1);
        zork_close(fds[1]);
        /* The worker inherits the driver's open fds (pipes, /dev/null, …).
         * Close everything above 2 so the program sees a fresh fd table
         * (the harness's tests assume fopen returns fd 3). */
        {
            long f;
            for (f = 3; f < 1024; f++) zork_close((int)f);
        }
        /* stdin: point at /dev/null when no payload, else write below */
        if (stdin_data) {
            /* worker writes stdin through a second pipe */
            int in_fds[2];
            if (z_pipe2(in_fds, 0) == 0) {
                z_dup2(in_fds[0], 0);
                zork_close(in_fds[0]);
                /* the payload is small; write it from this child before exec */
                zork_write(in_fds[1], stdin_data, zork_strlen(stdin_data));
                zork_close(in_fds[1]);
            }
        } else {
            long dn = zork_open("/dev/null", 0, 0);
            if (dn >= 0) {
                z_dup2(dn, 0);
                zork_close(dn);
            }
        }
        z_alarm(30);  /* bound runaway programs */
        z_execve(out_bin, (char *[]){ out_bin, NULL }, NULL);
        zork_puts(2, "sigc test: exec failed: ");
        zork_puts(2, out_bin);
        zork_puts(2, "\n");
        z_exit(127);
    }
    zork_close(fds[1]);
    char obuf[8192];
    long olen = 0;
    char tmp[4096];
    long r;
    while ((r = zork_read(fds[0], tmp, (long)sizeof tmp)) > 0) {
        long m;
        for (m = 0; m < r && olen < (long)sizeof obuf - 1; m++)
            obuf[olen++] = tmp[m];
    }
    zork_close(fds[0]);
    obuf[olen] = '\0';
    int status = 0;
    z_wait4(pid, &status, 0, NULL);
    rc = ((status & 0x7f) == 0) ? ((status >> 8) & 0xff) : -1;

    long bad = 0;
    if (halt) {
        if (rc == 0) {
            zork_puts(2, "  \xE2\x9C\x97 expected non-zero exit (halt) but got 0\n");
            bad = 1;
        }
    } else if (rc != 0) {
        zork_puts(2, "  \xE2\x9C\x97 run exited with code ");
        zork_write_int(2, rc);
        zork_puts(2, "\n");
        bad = 1;
    }
    /* Byte-for-byte compare: expected may contain NULs (test_null.sig). */
    long match = (olen == eo_len) && z_bytes_eq(obuf, eo, eo_len);
    if (!bad && !match) {
        zork_puts(2, "  \xE2\x9C\x97 output mismatch\n");
        zork_puts(2, "    expected: ");
        zork_write(2, eo, eo_len);
        zork_puts(2, "\n");
        zork_puts(2, "    actual:   ");
        zork_puts(2, obuf);
        zork_puts(2, "\n");
        bad = 1;
    }
    if (!bad) {
        zork_puts(2, "  \xE2\x9C\x93 output matches expected\n");
    }
    z_exit(bad ? 1 : 0);
}

/* ── report one file's result in file order ───────────────────────────────
 * A file's g_exit_codes entry is the PASS marker: 0 = the test passed
 * (a plain compile succeeded, an expected failure failed as expected, or
 * an expected-output run matched). Non-zero = the test failed. */
static void z_report_file(long i) {
    const char *name = z_basename(g_paths[i]);
    zork_puts(1, "\n─── ");
    zork_puts(1, g_paths[i]);
    zork_puts(1, " ───\n");
    if (z_is_skip(name)) {
        zork_puts(1, "  \xE2\x8E\xB7 skipped (skip annotation)\n");
        return;
    }
    long ef = z_find_ef(name);
    long eo = z_find_eo(name);
    if (g_err_lens[i] > 0) {
        zork_puts(1, g_errs[i]);
        if (g_errs[i][g_err_lens[i] - 1] != '\n') zork_puts(1, "\n");
    }
    if (g_exit_codes[i] == 0) {
        if (ef >= 0) {
            zork_puts(1, "  \xE2\x9C\x93 expected failure (failed as expected)\n");
        } else if (eo >= 0) {
            zork_puts(1, "  \xE2\x9C\x93 output matches expected\n");
        } else {
            zork_puts(1, "  \xE2\x9C\x93 passed\n");
        }
    } else {
        if (ef >= 0) {
            zork_puts(1, "  \xE2\x9C\x97 expected failure check failed\n");
        } else if (eo >= 0) {
            zork_puts(1, "  \xE2\x9C\x97 expected output check failed\n");
        } else {
            zork_puts(1, "  \xE2\x9C\x97 failed");
            if (g_exit_codes[i] > 0) {
                zork_puts(1, " (exit ");
                zork_write_int(1, g_exit_codes[i]);
                zork_puts(1, ")");
            } else {
                zork_puts(1, " (killed by signal)");
            }
            zork_puts(1, "\n");
        }
    }
}

/* ── entry point: called from main.s when argv[1] == "test" ─────────────── */
int sigc_test_run(int argc, char **argv) {
    const char *pos[MAX_FILES];
    long npos = 0;
    long jobs = 0;
    long keep = 0;
    long i, j;

    /* Parse options after "test": -j N, --keep, then positional args. */
    for (i = 2; i < argc; i++) {
        const char *a = argv[i];
        if (a[0] == '-' && a[1] == 'j') {
            if (a[2] == '\0') {
                if (i + 1 < argc) jobs = z_parse_long(argv[++i]);
            } else {
                jobs = z_parse_long(a + 2);
            }
        } else if (z_strcmp(a, "--keep") == 0) {
            keep = 1;
        } else if (a[0] == '-') {
            zork_puts(2, "sigc test: ignoring unknown option: ");
            zork_puts(2, a);
            zork_puts(2, "\n");
        } else if (npos < MAX_FILES) {
            pos[npos++] = a;
        }
    }

    long nfiles;
    long explicit = 0;
    if (npos == 0) {
        nfiles = z_scan_dir("tests/");
    } else if (z_ends_with(pos[0], ".sig")) {
        explicit = 1;
        nfiles = 0;
        for (i = 0; i < npos && nfiles < MAX_FILES; i++) {
            z_strcpy(g_paths[nfiles++], pos[i]);
        }
    } else {
        nfiles = z_scan_dir(pos[0]);
    }

    if (nfiles < 0) return 1;
    if (nfiles == 0) {
        zork_puts(2, "sigc test: no test_*.sig files found");
        if (explicit) zork_puts(2, " in the explicit list");
        zork_puts(2, "\n");
        return 1;
    }
    /* Grades are read from each file's own annotations. */
    for (i = 0; i < nfiles; i++) z_scan_annotations(g_paths[i]);
    z_sort_paths(nfiles);
    if (jobs <= 0) jobs = z_cpu_count();
    if (jobs > nfiles) jobs = nfiles;

    /* --keep outputs land in build/; make sure the directory exists. */
    if (keep) z_mkdir("build", 0755);

    long next = 0;
    long active = 0;
    long failed = 0;
    long skipped = 0;

    while (next < nfiles || active > 0) {
        /* Fill the pool: one worker per file, re-exec sigc. */
        while (active < jobs && next < nfiles) {
            const char *name = z_basename(g_paths[next]);
            long ef = z_find_ef(name);
            long eo = z_find_eo(name);
            if (z_is_skip(name)) {
                skipped++;
                next++;
                continue;
            }
            /* Expected-failure wins over expected-output (mirrors the
             * python harness: EXPECTED_FAILURES is checked first). */
            if (ef >= 0) eo = -1;
            int fds[2];
            if (z_pipe2(fds, O_NONBLOCK) != 0) { fds[0] = -1; fds[1] = -1; }
            long pid = z_fork();
            if (pid < 0) {
                zork_puts(2, "sigc test: fork failed for ");
                zork_puts(2, g_paths[next]);
                zork_puts(2, "\n");
                g_exit_codes[next] = -1;
                failed++;
                next++;
                continue;
            }
            if (pid == 0) {
                /* ── child: capture stderr, run the file, exit 0/1 ── */
                if (fds[1] >= 0) {
                    zork_close(fds[0]);
                    z_dup2(fds[1], 2);
                    zork_close(fds[1]);
                }
                if (eo >= 0) {
                    const char *stdin_data = z_stdin_for(name);
                    long halt = z_is_halt(name);
                    z_worker_run_pipeline(argv[0], g_paths[next],
                                          g_eo_expected[eo], g_eo_len[eo], next,
                                          stdin_data, halt);
                }
                /* plain / expect_fail: compile one file, exit with its code */
                char out[MAX_PATH];
                if (keep) {
                    char num[24];
                    z_itoa(num, next);
                    z_strcpy(out, "build/test_out_");
                    z_strcat(out, num);
                    z_strcat(out, ".s");
                } else {
                    z_strcpy(out, "/dev/null");
                }
                char *cargv[5];
                cargv[0] = argv[0];
                cargv[1] = g_paths[next];
                cargv[2] = "-o";
                cargv[3] = out;
                cargv[4] = NULL;
                z_execve(argv[0], cargv, NULL);
                zork_puts(2, "sigc test: exec failed: ");
                zork_puts(2, argv[0]);
                zork_puts(2, "\n");
                z_exit(127);
            }
            /* ── parent ── */
            if (fds[0] >= 0) zork_close(fds[1]);
            g_children[active].pid = pid;
            g_children[active].file_idx = next;
            g_children[active].pipe_fd = fds[0];
            active++;
            next++;
        }

        /* Reap one child, drain its pipe, record its exit code. */
        int status = 0;
        long wpid = z_wait4(-1, &status, 0, NULL);
        long slot = -1;
        for (j = 0; j < active; j++) {
            if (g_children[j].pid == wpid) { slot = j; break; }
        }
        if (slot >= 0) {
            long idx = g_children[slot].file_idx;
            long fd = g_children[slot].pipe_fd;
            if (fd >= 0) {
                char tmp[1024];
                long r;
                while ((r = zork_read(fd, tmp, (long)sizeof tmp)) > 0) {
                    long m;
                    for (m = 0; m < r && g_err_lens[idx] < MAX_ERR - 1; m++)
                        g_errs[idx][g_err_lens[idx]++] = tmp[m];
                }
                zork_close(fd);
            }
            g_errs[idx][g_err_lens[idx]] = '\0';
            long code = ((status & 0x7f) == 0) ? ((status >> 8) & 0xff) : -1;
            g_exit_codes[idx] = code;
            const char *name = z_basename(g_paths[idx]);
            long ef = z_find_ef(name);
            long eo = z_find_eo(name);
            if (ef >= 0) {
                /* expected failure: pass when it failed AND (if given) the
                 * stderr contains the expected substring; otherwise the
                 * file is a hard failure (g_exit_codes stays non-zero). */
                long pass = 0;
                if (code != 0 && code != -1) {
                    pass = 1;
                    if (g_ef_contains[ef][0] != '\0')
                        pass = z_contains_ci(g_errs[idx], g_ef_contains[ef]);
                }
                if (pass) {
                    g_exit_codes[idx] = 0;  /* "passed" marker */
                } else {
                    if (code == 0) g_exit_codes[idx] = 1;  /* compiled OK: fail */
                    failed++;
                }
            } else if (eo >= 0) {
                /* expected-output worker exits 0 (pass) / 1 (fail) itself */
                if (code != 0) failed++;
            } else if (code != 0) {
                failed++;
            }
            g_children[slot] = g_children[active - 1];
            active--;
        }
    }

    /* Report in file order (banner + captured stderr for failures). */
    long passed = 0;
    for (i = 0; i < nfiles; i++) {
        z_report_file(i);  /* prints the skipped marker for skipped files */
        if (!z_is_skip(z_basename(g_paths[i])) && g_exit_codes[i] == 0)
            passed++;
    }

    zork_puts(1, "\n────────────────────────────\n");
    zork_write_int(1, nfiles - skipped);
    zork_puts(1, " files, ");
    zork_write_int(1, passed);
    zork_puts(1, " passed, ");
    zork_write_int(1, failed);
    zork_puts(1, " failed");
    if (skipped > 0) {
        zork_puts(1, ", ");
        zork_write_int(1, skipped);
        zork_puts(1, " skipped");
    }
    zork_puts(1, "\n");

    return failed > 255 ? 255 : (int)failed;
}
