/* ═══════════════════════════════════════════════════════════════════════════
 * zork_helpers.h — Shared raw syscall helpers for the Zork Protocol
 *
 * These are used by zork.c, zork_context.c, and zork_semantic.c.
 * Each translation unit gets its own copy (static inline) so there's no
 * linker conflict — and we avoid triplicating the implementations.
 * ═══════════════════════════════════════════════════════════════════════════ */

#ifndef ZORK_HELPERS_H
#define ZORK_HELPERS_H

#include <stddef.h>
#include <stdint.h>

/* ── raw write syscall (x86-64 Linux, SYS_WRITE=1) ──────────────────────── */
static inline long zork_write(int fd, const void *buf, long len) {
    long ret;
    __asm__ volatile (
        "syscall"
        : "=a"(ret)
        : "0"(1L), "D"((long)fd), "S"(buf), "d"(len)
        : "memory", "rcx", "r11"
    );
    return ret;
}

/* ── strlen (no libc) ────────────────────────────────────────────────────── */
static inline long zork_strlen(const char *s) {
    long n = 0;
    while (s && s[n]) n++;
    return n;
}

/* ── puts — write a null-terminated string to fd ─────────────────────────── */
static inline void zork_puts(int fd, const char *s) {
    long len = zork_strlen(s);
    if (len > 0) zork_write(fd, s, len);
}

/* ── putc — write a single character to fd ───────────────────────────────── */
static inline void zork_putc(int fd, char c) {
    zork_write(fd, &c, 1);
}

/* ── putuint — write an unsigned integer as decimal to fd ────────────────── */
static inline void zork_putuint(int fd, unsigned long n) {
    char buf[24];
    int  i = 23;
    buf[i] = '\0';
    if (n == 0) {
        buf[--i] = '0';
    } else {
        while (n > 0) {
            buf[--i] = '0' + (n % 10);
            n /= 10;
        }
    }
    zork_puts(fd, &buf[i]);
}

/* ── write_int — write a signed integer as decimal to fd ─────────────────── */
static inline void zork_write_int(int fd, long n) {
    if (n < 0) {
        zork_putc(fd, '-');
        n = -n;
    }
    zork_putuint(fd, (unsigned long)n);
}

/* ── raw open syscall (SYS_OPEN=2; flags 0 = O_RDONLY) ─────────────────── */
static inline long zork_open(const char *path, long flags, long mode) {
    long ret;
    __asm__ volatile (
        "syscall"
        : "=a"(ret)
        : "0"(2L), "D"((long)path), "S"(flags), "d"(mode)
        : "memory", "rcx", "r11"
    );
    return ret;
}

/* ── raw read syscall (SYS_READ=0) ─────────────────────────────────────── */
static inline long zork_read(int fd, void *buf, long len) {
    long ret;
    __asm__ volatile (
        "syscall"
        : "=a"(ret)
        : "0"(0L), "D"((long)fd), "S"(buf), "d"(len)
        : "memory", "rcx", "r11"
    );
    return ret;
}

/* ── raw close syscall (SYS_CLOSE=3) ───────────────────────────────────── */
static inline long zork_close(int fd) {
    long ret;
    __asm__ volatile (
        "syscall"
        : "=a"(ret)
        : "0"(3L), "D"((long)fd)
        : "memory", "rcx", "r11"
    );
    return ret;
}

/* ── raw getcwd syscall (SYS_GETCWD=79) ────────────────────────────────── */
static inline long zork_getcwd(char *buf, long size) {
    long ret;
    __asm__ volatile (
        "syscall"
        : "=a"(ret)
        : "0"(79L), "D"(buf), "S"(size)
        : "memory", "rcx", "r11"
    );
    return ret;
}

#endif /* ZORK_HELPERS_H */
