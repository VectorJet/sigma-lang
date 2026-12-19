// sigcc: floating-point contraction, sqrt/fabs as instructions, and int
// indexes as 64-bit sums (sigil idxwide.c) with the vector loops they give.
// The loops run against copies whose index goes through a volatile global,
// which stay scalar. main returns 42 when every check holds.
#include <errno.h>
#include <math.h>
#include <string.h>

#define NOINL __attribute__((noinline))
static int fails;
#define CHECK(c) do { if (!(c)) fails++; } while (0)

// x*x - y with x*x inexact: 0 when the product rounds first, the rounding
// error when it does not
NOINL double split(double x, double y) { double t = x * x; return t - y; }
NOINL double off(double x, double y) {
#pragma STDC FP_CONTRACT OFF
  return x * x - y;
}
NOINL double nested(double x, double y) {
  {
#pragma STDC FP_CONTRACT OFF
    if (x * x - y != 0) return 1;
  }
  return x * x - y;
}
NOINL double fused(double x, double y) { return x * x - y; }
NOINL long imadd(long a, long b, long c) { return a * b + c; }
NOINL long imsub(long a, long b, long c) { return c - a * b; }
NOINL int wmadd(int a, int b, int c) { return c - a * b; }

#define N 160
static float a0[N], b0[N], a1[N], b1[N];
volatile int vj;

#define LOOP(name, body) \
  NOINL void name##_v(float *x, float *y, int n, int r, int k) { \
    for (int j = 1; j < n; j++) { body; } } \
  NOINL void name##_s(float *x, float *y, int n, int r, int k) { \
    for (vj = 1; vj < n; vj++) { int j = vj; body; } }

LOOP(fwd, x[r * k + j] = x[r * k + j + 1] * 2.f; y[j] = x[r * k + j])
LOOP(bwd, x[r * k + j] = x[r * k + j - 1] * .5f)
LOOP(far, x[r * k + j] = x[r * k + j + 4])
LOOP(farb, x[r * k + j] = x[r * k + j - 4])
LOOP(sten, x[j] = y[(r - 1) * k + j] + y[(r + 1) * k + j] - y[r * k + j - 1] - y[r * k + j + 1])
LOOP(two, x[j] = y[j]; x[j + 1] = y[j + 1] + 1.f)
LOOP(next, x[j + 1] = y[j] + x[j + 5])
LOOP(back, x[r * k - j + k] = y[r * k + j - 1] - x[j + r])

typedef void Fn(float *, float *, int, int, int);
static void run(Fn *v, Fn *s) {
  for (int same = 0; same < 2; same++)
    for (int o = -5; o <= 5; o++)
      for (int n = 0; n < 20; n++) {
        for (int i = 0; i < N; i++) {
          a0[i] = a1[i] = i;
          b0[i] = b1[i] = (i * 7) % 31;
        }
        v(a0 + 40 + o, (same ? a0 : b0) + 40, n, 2, 20);
        s(a1 + 40 + o, (same ? a1 : b1) + 40, n, 2, 20);
        CHECK(!memcmp(a0, a1, sizeof a0) && !memcmp(b0, b1, sizeof b0));
      }
}

int main(void) {
  volatile double vx = 1 + 0x1p-30;  // not folded at compile time
  double x = vx, y = x * x;
  CHECK(split(x, y) == 0);
  CHECK(off(x, y) == 0);
  CHECK(nested(x, y) != 1);
  double f = fused(x, y);
  CHECK(f == 0 || f == 0x1p-60);  // allowed to round once, not required
  CHECK(imadd(3, -5, 100) == 85 && imsub(3, -5, 100) == 115);
  CHECK(wmadd(1 << 20, 1 << 10, 7) == 7 - (1 << 30));

  CHECK(sqrt(x * 0 + 2.25) == 1.5 && sqrtf(6.25f) == 2.5f);
  CHECK(fabs(-x) == x && signbit(fabs(-0.0)) == 0);
  errno = 0;
  volatile double m = -1;
  double r = sqrt(m);
  CHECK(r != r && errno == EDOM);

  run(fwd_v, fwd_s);
  run(bwd_v, bwd_s);
  run(far_v, far_s);
  run(farb_v, farb_s);
  run(sten_v, sten_s);
  run(two_v, two_s);
  run(next_v, next_s);
  run(back_v, back_s);
  return fails ? 1 : 42;
}
