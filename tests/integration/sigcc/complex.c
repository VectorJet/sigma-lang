// sigcc: _Complex. A complex value is the aggregate { re, im }, which every
// C ABI passes as a homogeneous float aggregate; + - == and negation are
// inline, * is the textbook product with libgcc's __mul?c3 when both parts
// come out NaN (C99 Annex G, as clang does), / is __div?c3. Imaginary
// constants (1.0iF, glibc's I), __real__ / __imag__ (also as lvalues).
// main returns 42 when every check holds.
#include <complex.h>
#include <math.h> // macros only: the fixture links no libm

static int fails;
#define CHECK(c) do { if (!(c)) fails++; } while (0)
#define ABS(x) ((x) < 0 ? -(x) : (x))

struct P { int k; double complex z; };
static double complex sq(double complex z) { return z * z; }
static float complex fmul(float complex a, float complex b) { return a * b; }

int main(void) {
  double complex a = 1.0 + 2.0 * I, b = 3 - I;
  CHECK(creal(a + b) == 4 && cimag(a + b) == 1);
  CHECK(a * b == 5.0 + 5.0 * I);
  double complex q = a / b;
  CHECK(ABS(creal(q) - 0.1) < 1e-15 && ABS(cimag(q) - 0.7) < 1e-15);
  CHECK(sq(I) == -1);
  CHECK(__real__ a == 1 && __imag__ a == 2);
  __imag__ a = 5;
  CHECK(cimag(a) == 5);
  CHECK(-b == -3 + I && a != b && !(a == b));
  CHECK(1 / cimag(-(double complex)1.0) < 0); // -0, not 0
  double complex t = 3.0 + 4.0 * I;
  CHECK(creal(t * conj(t)) == 25 && cimag(t * (double complex)conj(t)) == 0);
  struct P p = {1, 2.5 * I};
  CHECK(creal(p.z) == 0 && cimag(p.z) == 2.5);
  float complex f = fmul(1.0f + 1.0fi, 1.0f - 1.0fi);
  CHECK(crealf(f) == 2 && cimagf(f) == 0);
  double complex z = 0;
  CHECK(!z);
  z += 1;
  z *= I;
  CHECK(z == I && (double)z == 0 && (int)(z * I) == -1);
  double complex inf = INFINITY + 0.0 * I;
  double complex r = inf * (0.0 + 1.0 * I); // Annex G: an infinity, not NaN + NaN i
  CHECK(cimag(r) == INFINITY || cimag(r) == -INFINITY || creal(r) == INFINITY || creal(r) == -INFINITY);
#ifndef __x86_64__
  long double complex L = 1.0L + 2.0L * I;
  L = L * L;
  CHECK(creall(L) == -3 && cimagl(L) == 4);
#endif
  return fails ? fails : 42;
}
