// sigcc: a value stored in one iteration and loaded in a later one stays in a
// register (sigil loopfwd.c). Each loop runs against a copy whose index goes
// through a volatile global and which therefore keeps every load, on separate
// and on overlapping arrays. main returns 42 when every check holds.
#include <stdio.h>
#include <string.h>

#define NOINL __attribute__((noinline))
#define N 96
static int fails;
volatile int vj;

#define LOOP(T, name, first, body) \
  NOINL void name##_v(T *x, T *y, int n, int k) { \
    for (int j = first; j < n; j++) { body; } } \
  NOINL void name##_s(T *x, T *y, int n, int k) { \
    for (vj = first; vj < n; vj++) { int j = vj; body; } }

#define ALL(T, p) \
  LOOP(T, p##one, 1, x[j] = x[j - 1] * 3 + y[j]) \
  LOOP(T, p##two, 2, x[j] = x[j] + x[j - 1] * y[j] + x[j - 2]) \
  LOOP(T, p##gap, 2, x[j] = x[j - 2] + y[j]) \
  LOOP(T, p##up, 0, x[j] = x[j + 1] + y[j]) \
  LOOP(T, p##acc, 0, x[k] += y[j] * 2) \
  LOOP(T, p##accalias, 0, x[k] += y[j]; y[j + 1] = 5) \
  LOOP(T, p##kill, 1, x[j] = 7; x[j - 1] = x[j - 1] + y[j]; x[j] = x[j] + 1) \
  LOOP(T, p##last, 1, T t = x[j - 1]; x[j] = t + 1; x[j] = t + y[j]) \
  LOOP(T, p##pair, 1, x[j] = y[j - 1] + 1; y[j] = x[j] * 2) \
  LOOP(T, p##down, 0, x[20 - j] = x[21 - j] + y[j]) \
  LOOP(T, p##over, 1, T t = x[j - 1]; x[j] = t + 1; x[j + 1] = t) \
  LOOP(T, p##cst, 1, y[j] = x[j - 1]; x[j] = 9)

ALL(float, f)
ALL(double, d)
ALL(int, i)
ALL(long, l)
ALL(short, h)
ALL(unsigned char, b)

#define RUN(T, f) do { \
  static T a0[N], b0[N], a1[N], b1[N]; \
  for (int same = 0; same < 2; same++) \
    for (int o = -3; o <= 3; o++) \
      for (int n = 0; n < 20; n++) { \
        for (int i = 0; i < N; i++) { \
          a0[i] = a1[i] = i % 5; \
          b0[i] = b1[i] = (i * 7) % 3; \
        } \
        f##_v(a0 + 30 + o, (same ? a0 : b0) + 30, n, 4); \
        f##_s(a1 + 30 + o, (same ? a1 : b1) + 30, n, 4); \
        if (memcmp(a0, a1, sizeof a0) || memcmp(b0, b1, sizeof b0)) { \
          fails++; \
          printf("%s same=%d o=%d n=%d\n", #f, same, o, n); \
        } \
      } } while (0)

#define RUNS(T, p) \
  RUN(T, p##one); RUN(T, p##two); RUN(T, p##gap); RUN(T, p##up); \
  RUN(T, p##acc); RUN(T, p##accalias); RUN(T, p##kill); RUN(T, p##last); \
  RUN(T, p##pair); RUN(T, p##down); RUN(T, p##over); RUN(T, p##cst)

// globals: distinct objects, so each recurrence goes through
static double ga[N], gb[N], gc[N];
NOINL void coupled(int n) {
  for (int i = 1; i < n; i++) {
    ga[i] = gb[i - 1] + gc[i] * 2;
    gb[i] = ga[i] + gc[i];
  }
}

// a byte pointer may alias anything
NOINL int bytes(int *p, unsigned char *q, int n) {
  for (int i = 1; i < n; i++) {
    p[i] = p[i - 1] + 1;
    q[i] = 3;
  }
  return p[n - 1];
}

// the loop must not read past what iteration one reads
NOINL void edge(double *p, int n) {
  for (int i = 2; i < n; i++)
    p[i] = p[i - 2] * 2;
}

// a volatile object keeps its accesses, a pointer walks
NOINL int vol(volatile int *p, int n) {
  for (int i = 1; i < n; i++)
    p[i] = p[i - 1] + 1;
  return p[n - 1];
}
NOINL void walk(double *p, int n) {
  do {
    p[1] = p[0] * 3;
    p++;
  } while (--n);
}

int main(void) {
  RUNS(float, f);
  RUNS(double, d);
  RUNS(int, i);
  RUNS(long, l);
  RUNS(short, h);
  RUNS(unsigned char, b);

  for (int i = 0; i < N; i++) gc[i] = i;
  gb[0] = 1;
  coupled(6);
  if (ga[5] != 41 || gb[5] != 46) fails++;

  int w[8] = {1};
  if (bytes(w, (unsigned char *)w, 8) != w[7]) fails++;
  int w2[8] = {1}, e2[8] = {1};
  bytes(w2, (unsigned char *)w2 + 3, 8);
  for (vj = 1; vj < 8; vj++) {
    e2[vj] = e2[vj - 1] + 1;
    ((unsigned char *)e2 + 3)[vj] = 3;
  }
  if (memcmp(w2, e2, sizeof w2)) fails++;

  double p[8] = {1, 2, 3};
  edge(p, 8);
  if (p[6] != 8 || p[7] != 16) fails++;
  volatile int q[5] = {4};
  if (vol(q, 5) != 8) fails++;
  double r[5] = {1};
  walk(r, 4);
  if (r[4] != 81) fails++;
  return fails ? 1 : 42;
}
