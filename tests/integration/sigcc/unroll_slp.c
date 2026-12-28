// sigcc: loops over small local arrays unroll and the arrays become values
// (sigil unroll.c), many values at once stay in registers by next use
// (spill.c), and x/y pairs share a vector register (slp.c). Each function
// runs against a copy whose loop counters are volatile, which keeps every
// loop and every access. main returns 42 when every check holds.
#include <math.h>
#include <stdio.h>
#include <string.h>

#pragma STDC FP_CONTRACT OFF
#define NOINL __attribute__((noinline))
static int fails;

// bodies in a plane or in space; d2 is where a pair's lanes are summed
#define BODIES(name, I, N, Z, EXTRA) \
  NOINL double name(const double *p, int steps, double dt) { \
    double x[N], y[N], z[N], vx[N], vy[N], vz[N], m[N], e = 0; \
    I i, j; \
    for (i = 0; i < N; i++) { \
      x[i] = p[i]; y[i] = p[i + 1]; z[i] = p[i + 2]; \
      vx[i] = p[i + 3]; vy[i] = p[i + 4]; vz[i] = p[i + 5]; \
      m[i] = p[i + 6] + 9; \
    } \
    for (int s = 0; s < steps; s++) { \
      for (i = 0; i < N; i++) \
        for (j = i + 1; j < N; j++) { \
          double dx = x[i] - x[j], dy = y[i] - y[j], dz = z[i] - z[j]; \
          double d2 = dx * dx + dy * dy + Z * (dz * dz) + 0.25; \
          double g = dt / (d2 * sqrt(d2)), a = m[j] * g, b = m[i] * g; \
          vx[i] -= dx * a; vy[i] -= dy * a; vz[i] -= dz * a; \
          vx[j] += dx * b; vy[j] += dy * b; vz[j] += dz * b; \
          EXTRA; \
        } \
      for (i = 0; i < N; i++) { \
        x[i] += dt * vx[i]; y[i] += dt * vy[i]; z[i] += dt * vz[i]; \
      } \
    } \
    for (i = 0; i < N; i++) \
      e = e * 3 + x[i] - y[i] * 2 + z[i] + vx[i] * vy[i] - vz[i]; \
    return e; \
  }

#define BOTH(name, N, Z, EXTRA) \
  BODIES(name##_u, int, N, Z, EXTRA) \
  BODIES(name##_v, volatile int, N, Z, EXTRA)

BOTH(five, 5, 1, (void)0)
BOTH(two, 2, 1, (void)0)
BOTH(flat, 4, 0, (void)0)
BOTH(lane, 4, 1, e += dx)               // one lane is read as well
BOTH(split, 3, 1, if (dx > 0.5) vy[i] *= 0.5) // the lanes part ways
BOTH(cross, 3, 1, vx[j] = vy[j] * 0.25 + vx[j])

// trip counts from none up, bounds that depend on the loops around
#define NEST(name, I) \
  NOINL unsigned long name(const double *p, int k) { \
    unsigned a[8]; \
    unsigned long h = 0; \
    I i, j, l; \
    for (i = 0; i < 8; i++) a[i] = (unsigned)(p[i] * 4 + 40); \
    for (int s = 0; s < k; s++) \
      for (i = 0; i < 6; i++) { \
        for (j = i + 2; j < 8; j++) { \
          a[i] = a[i] * 3 + a[j]; \
          for (l = j; l < 7; l++) a[l + 1] ^= a[l] >> 3; \
          if (a[j] & 1) h += a[i]; \
        } \
        for (j = 5; j < i; j++) a[j] = 7; \
      } \
    for (i = 0; i < 8; i++) h = h * 31 + a[i]; \
    return h; \
  }
NEST(nest_u, int)
NEST(nest_v, volatile int)

// an index that counts down, and twice a value
NOINL long down(const long *a, long n) {
  long s = 0;
  for (long i = 0; i < n; i++) s = s * 5 + a[n - 1 - i] * -8 + i * -1;
  return s;
}
NOINL double twice(double x, double y) { return 2.0 * x * y + x * 2.0; }

static void same(const char *what, double a, double b) {
  if (memcmp(&a, &b, sizeof a)) {
    printf("%s: %.17g, expected %.17g\n", what, a, b);
    fails++;
  }
}

int main(void) {
  double p[16];
  for (int i = 0; i < 16; i++) p[i] = (i * 37 % 19) * 0.75 - 3.5;
  for (int s = 0; s < 40; s += 3) {
#define T(f) same(#f, f##_u(p, s, 0.01), f##_v(p, s, 0.01))
    T(five); T(two); T(flat); T(lane); T(split); T(cross);
    if (nest_u(p, s) != nest_v(p, s)) {
      printf("nest %d\n", s);
      fails++;
    }
  }
  long a[4] = {3, -1, 4, 1};
  long want = 0;
  for (volatile long i = 0; i < 4; i++) want = want * 5 - 8 * a[3 - i] - i;
  if (down(a, 4) != want) {
    printf("down\n");
    fails++;
  }
  same("twice", twice(-0.0, 3), -0.0);
  same("twice", twice(1.5, 0.25), 3.75);
  return fails ? 1 : 42;
}
