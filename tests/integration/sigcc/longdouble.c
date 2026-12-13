// sigcc: long double, IEEE binary128 on arm64 and rv64: a { f128 } aggregate
// in sigil (one SIMD register on arm64, a GPR pair on rv64), with libgcc's
// soft-float for arithmetic, comparisons and conversions. amd64's x87 long
// double is not supported, so there it checks nothing. main returns 42 when
// every check holds.
#include <stdio.h>
#include <string.h>

static int fails;
#define CHECK(c) do { if (!(c)) fails++; } while (0)

#ifndef __x86_64__
static long double half(long double x) { return x / 2; }
struct S { int k; long double v; };
static struct S mk(long double v) { struct S s = {7, v}; return s; }
static long double table[] = {0.5L, -2, 1e300L * 10};
#endif

int main(void) {
#ifndef __x86_64__
  long double a = 1.5L, b = 2.25;
  long double s = a + b, m = s * s;
  CHECK(m == 14.0625L);
  CHECK((double)m == 14.0625);
  CHECK(half(m) > 7 && half(m) < 7.1L && !(half(m) <= 7) && half(m) != 0);
  CHECK((int)m == 14 && (long)-m == -14 && (unsigned)m == 14u);
  CHECK((float)m == 14.0625f && (long double)14.0625f == m);
  CHECK((long double)-3 == -3.0L && (long double)4000000000u == 4e9L);
  long double third = 1.0L / 3;
  CHECK(third != (double)third); // more precision than a double
  CHECK(table[0] == 0.5L && table[1] == -2 && table[2] > 1e300);
  struct S st = mk(-m);
  CHECK(st.k == 7 && st.v == -14.0625L);
  long double z = 0;
  CHECK(!z && (z ? 0 : 1));
  m += 1;
  m++;
  CHECK(m == 16.0625L);
  char buf[64];
  snprintf(buf, sizeof buf, "%.6Lf", third); // a variadic long double
  CHECK(!strcmp(buf, "0.333333"));
#endif
  return fails ? fails : 42;
}
