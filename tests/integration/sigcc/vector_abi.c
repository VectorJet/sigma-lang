// How vectors, and the structs and unions that hold them, are passed and
// returned. Built twice, with -DCALLER and with -DCALLEE, by sigcc and by
// gcc: every mix has to agree (tests/harness/sigcc.sig). With neither it is
// both halves, for the plain run.

#if !defined(CALLER) && !defined(CALLEE)
#define CALLER
#define CALLEE
#endif

typedef char c2 __attribute__((vector_size(2)));
typedef char c4 __attribute__((vector_size(4)));
typedef short s8 __attribute__((vector_size(8)));
typedef int i8 __attribute__((vector_size(8)));
typedef float f8 __attribute__((vector_size(8)));
typedef long l8 __attribute__((vector_size(8)));
typedef unsigned char b16 __attribute__((vector_size(16)));
typedef int i16 __attribute__((vector_size(16)));
typedef float f16 __attribute__((vector_size(16)));
typedef double d16 __attribute__((vector_size(16)));
typedef float f32 __attribute__((vector_size(32)));
typedef long l64 __attribute__((vector_size(64)));

typedef struct { f16 a; } S1;
typedef struct { f16 a, b; } S2;
typedef struct { f8 a, b; } S3;
typedef struct { i8 a; } S4;
typedef struct { f8 a; double b; } S5;
typedef struct { f8 a; float b; float c; } S6;
typedef struct { i16 a[4]; } S7;
typedef struct { f32 a; } S8;
typedef struct { c4 a, b; } S9;
typedef struct { long a; i8 b; } S10;
typedef struct { int a, pad[3]; f16 b; } S11;
typedef struct { S3 a; f8 b; } S12;
typedef struct { f16 a; f32 b; } S14;
typedef struct { long a, b; } P16;
typedef struct { f8 a; int b, c; } S13;
typedef union { f16 a; int b[4]; } U1;
typedef union { f16 a; i16 b; } U2;
typedef union { f16 a; double b[2]; } U3;
typedef union { f16 a; long b; } U4;
typedef union { f16 a; double b; } U5;
typedef union { f8 a; float b[2]; } U6;
typedef union { double d; float f; } U7;
typedef union { float a[2]; struct { float x, y; } s; } U8;
typedef union { float a[3]; int i; } U9;
typedef union { float a[4]; } U10;
typedef union { double a[4]; } U11;
typedef union { S2 a; f16 b[2]; } U12;

#define TYPES(X) \
  X(c2) X(c4) X(s8) X(i8) X(f8) X(l8) X(b16) X(i16) X(f16) X(d16) X(f32) \
  X(l64) X(S1) X(S2) X(S3) X(S4) X(S5) X(S6) X(S7) X(S8) X(S9) X(S10) \
  X(S11) X(S12) X(S13) X(S14) X(P16) X(U1) X(U2) X(U3) X(U4) X(U5) X(U6) X(U7) X(U8) \
  X(U9) X(U10) X(U11) X(U12)

// The bytes of a value: small numbers, whatever the lanes are.
static void fill(void *p, int n, int seed) {
  unsigned char *b = p;
  for (int i = 0; i < n; i++)
    b[i] = (seed * 29 + i * 7) & 63;
}

static int same(void *p, int n, int seed) {
  unsigned char *b = p;
  for (int i = 0; i < n; i++)
    if (b[i] != ((seed * 29 + i * 7) & 63))
      return 0;
  return 1;
}

#define DECLARE(T) \
  T ret_##T(int seed); \
  T mid_##T(int x, T a, double d, T b, long y); \
  int many_##T(int x, T a, T b, char c, T d, float e, T f, T g, long h, T i, \
               T j, T k, double l, T m, short n); \
  int odd_##T(P16 a, P16 b, P16 c, P16 d, long e, T f, long g, T h, \
              double i, T j); \
  int var_##T(int n, ...); \
  T (*ptr_##T(void))(int);
TYPES(DECLARE)

#ifdef CALLEE
#define DEFINE(T) \
  T ret_##T(int seed) { T v; fill(&v, sizeof v, seed); return v; } \
  T mid_##T(int x, T a, double d, T b, long y) { \
    T bad; \
    fill(&bad, sizeof bad, 99); \
    return x == 1 && same(&a, sizeof a, 2) && d == 3 && y == 5 ? b : bad; \
  } \
  int many_##T(int x, T a, T b, char c, T d, float e, T f, T g, long h, T i, \
               T j, T k, double l, T m, short n) { \
    return x == 1 && same(&a, sizeof a, 2) && same(&b, sizeof b, 3) && \
           c == 4 && same(&d, sizeof d, 5) && e == 6 && \
           same(&f, sizeof f, 7) && same(&g, sizeof g, 8) && h == 9 && \
           same(&i, sizeof i, 10) && same(&j, sizeof j, 11) && \
           same(&k, sizeof k, 12) && l == 13 && same(&m, sizeof m, 14) && \
           n == 15; \
  } \
  int odd_##T(P16 a, P16 b, P16 c, P16 d, long e, T f, long g, T h, \
              double i, T j) { \
    return a.a == 1 && a.b == 2 && b.a == 3 && b.b == 4 && c.a == 5 && \
           c.b == 6 && d.a == 7 && d.b == 8 && e == 9 && \
           same(&f, sizeof f, 10) && g == 11 && same(&h, sizeof h, 12) && \
           i == 13 && same(&j, sizeof j, 14); \
  } \
  T (*ptr_##T(void))(int) { return ret_##T; }
TYPES(DEFINE)

// sigcc has no va_arg of an aggregate: a gcc callee reads sigcc's calls
#ifndef __sigcc__
#define DEFVAR(T) \
  int var_##T(int n, ...) { \
    __builtin_va_list ap; \
    int ok = 1; \
    __builtin_va_start(ap, n); \
    for (int i = 0; i < n; i++) { \
      T v = __builtin_va_arg(ap, T); \
      ok &= same(&v, sizeof v, i); \
      ok &= __builtin_va_arg(ap, int) == i; \
      ok &= __builtin_va_arg(ap, double) == i; \
    } \
    return ok; \
  }
TYPES(DEFVAR)
#endif
#endif

#ifdef CALLER
int printf(const char *, ...);

static int fails;
static void check(int ok, const char *what, const char *type) {
  if (!ok) {
    printf("%s %s\n", what, type);
    fails++;
  }
}

#define CALL(T) \
  static void call_##T(void) { \
    T v[15]; \
    for (int i = 0; i < 15; i++) \
      fill(&v[i], sizeof(T), i); \
    T r = ret_##T(7); \
    check(same(&r, sizeof r, 7), "return", #T); \
    r = ptr_##T()(8); \
    check(same(&r, sizeof r, 8), "return through a pointer", #T); \
    r = mid_##T(1, v[2], 3, v[4], 5); \
    check(same(&r, sizeof r, 4), "pass", #T); \
    check(many_##T(1, v[2], v[3], 4, v[5], 6, v[7], v[8], 9, v[10], v[11], \
                   v[12], 13, v[14], 15), "pass on the stack", #T); \
    P16 p = {1, 2}, q = {3, 4}, s = {5, 6}, t = {7, 8}; \
    check(odd_##T(p, q, s, t, 9, v[10], 11, v[12], 13, v[14]), \
          "pass after an odd number of words", #T); \
    VARCALL(T) \
  }
#ifdef VARIADIC
#define VARCALL(T) \
  check(var_##T(5, v[0], 0, 0.0, v[1], 1, 1.0, v[2], 2, 2.0, v[3], 3, 3.0, \
                v[4], 4, 4.0), "variadic", #T);
#else
#define VARCALL(T)
#endif
TYPES(CALL)

#define RUN(T) call_##T();
int main(void) {
  TYPES(RUN)
  return fails ? 1 : 42;
}
#endif
