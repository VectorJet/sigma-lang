// sigcc: variadic functions, va_list passed to libc, the bit-count
// builtins, and memory read at another type than it was written (what
// sigil's own C needs from sigcc). main returns 42 when every check holds.
#include <stdarg.h>
#include <stdio.h>
#include <string.h>

static int fails;
#define CHECK(c) do { if (!(c)) fails++; } while (0)

// named int, then n ints, a double and a char * through va_arg
static long sum(int n, ...) {
  va_list ap;
  va_start(ap, n);
  long s = 0;
  for (int i = 0; i < n; i++)
    s += va_arg(ap, int);
  double d = va_arg(ap, double);
  char *tail = va_arg(ap, char *);
  va_end(ap);
  return s + (long)(d * 4) + (long)strlen(tail);
}

// no named argument read after va_start: all in the variadic part,
// longs and doubles interleaved past the register save area
static double mix(int n, ...) {
  va_list ap;
  va_start(ap, n);
  double t = 0;
  for (int i = 0; i < n; i++) {
    long k = va_arg(ap, long);
    double f = va_arg(ap, double);
    t += (double)k * f;
  }
  va_end(ap);
  return t;
}

// a va_list handed on to libc, and a copy of it read twice
static int fmt(char *buf, const char *f, ...) {
  va_list ap, aq;
  va_start(ap, f);
  va_copy(aq, ap);
  int n = vsnprintf(buf, 64, f, ap);
  char again[64];
  vsnprintf(again, sizeof again, f, aq);
  va_end(aq);
  va_end(ap);
  return strcmp(buf, again) == 0 ? n : -1;
}

// a va_list as a parameter: va_arg on it in another function
static int next_int(va_list ap) { return va_arg(ap, int); }
static int vfirst2(int n, va_list ap) {
  int a = next_int(ap);
  (void)n;
  return a;
}
static int first2(int n, ...) {
  va_list ap;
  va_start(ap, n);
  int r = vfirst2(n, ap);
  va_end(ap);
  return r;
}

struct holder {
  char *p;
  long n;
};

int main(void) {
  char buf[64];
  char c = 'x';
  short h = -3;
  float fl = 1.5f;

  CHECK(sum(3, 1, 2, 3, 2.5, "abcd") == 6 + 10 + 4);
  CHECK(mix(10, 1L, 0.5, 2L, 0.5, 3L, 0.5, 4L, 0.5, 5L, 0.5, 6L, 0.5, 7L, 0.5,
            8L, 0.5, 9L, 0.5, 10L, 0.5) == 27.5);

  // char and short promote to int, float to double
  snprintf(buf, sizeof buf, "%c %d %.2f %s", c, h, fl, "s");
  CHECK(strcmp(buf, "x -3 1.50 s") == 0);
  CHECK(fmt(buf, "%d-%g-%s", 7, 2.25, "z") == 8);
  CHECK(strcmp(buf, "7-2.25-z") == 0);
  CHECK(first2(2, 99, 100) == 99);

  CHECK(__builtin_popcount(0xf0u) == 4);
  CHECK(__builtin_popcountl(0xff00ffUL) == 16);
  CHECK(__builtin_popcountll(~0ULL) == 64);
  CHECK(__builtin_ctz(8u) == 3);
  CHECK(__builtin_ctzll(1ULL << 40) == 40);
  CHECK(__builtin_clz(1u) == 31);
  CHECK(__builtin_clzll(1ULL) == 63);
  CHECK(__builtin_clzl(~0UL) == 0);

  // a union written as an integer and read as a float (sigil forwards
  // the store to the load)
  union { long l; double d; float f; int i; } u;
  u.l = 0x3ff8000000000000L;
  CHECK(u.d == 1.5);
  u.i = 0x3fc00000;
  CHECK(u.f == 1.5f);

  // a struct holding a pointer, copied (in integer chunks) and read
  char *msg = "hi";
  struct holder a = {msg, 2}, b;
  b = a;
  CHECK(b.p == msg && b.p[1] == 'i' && b.n == 2);

  return fails ? fails : 42;
}
