// sigcc: GNU vectors, __attribute__((vector_size(N))) (llvm-test-suite
// partialsums): + - * / % and unary - lane by lane, a scalar operand in
// every lane, op=, v[i], brace initializers. glibc's sys/cdefs.h defines
// __attribute__ away for a non-GCC compiler; sigcc ignores that, so the
// header below must not turn the vectors into scalars.
// main returns 42 when every check holds.
#include <stdio.h>

typedef double v2df __attribute__((vector_size(16)));
typedef int v4si __attribute__((vector_size(16)));

static int fails;
#define CHECK(c) do { if (!(c)) fails++; } while (0)

struct S { v4si a; int k; };

static v2df make(double a, double b) {
  v2df v;
  double *t = (double *)&v;
  t[0] = a;
  t[1] = b;
  return v;
}

static double sum(v2df x) { return x[0] + x[1]; }

v4si g = {5, 6, 7, 8};

int main(void) {
  CHECK(sizeof(v2df) == 16 && sizeof(v4si) == 16);

  v2df one = make(1, 1), kv = make(1, 2), acc = make(0, 0);
  for (int i = 0; i < 4; i++, kv += make(2, 2))
    acc += one / kv;
  CHECK(sum(acc) == 1 + 1.0 / 2 + 1.0 / 3 + 1.0 / 4 + 1.0 / 5 + 1.0 / 6 + 1.0 / 7 + 1.0 / 8);

  v4si a = {1, 2, 3, 4}, b = {10, 20, 30, 40};
  v4si c = -(a + b) * 3 + 1;
  CHECK(c[0] == -32 && c[1] == -65 && c[2] == -98 && c[3] == -131);
  CHECK((b % 7)[3] == 5 && (b / a)[2] == 10);

  struct S s;
  s.a = a;
  s.a *= 2;
  s.a -= b;
  CHECK(s.a[0] == -8 && s.a[3] == -32);

  static v4si part = {1, 2};
  CHECK(g[3] == 8 && part[1] == 2 && part[2] == 0);

  return fails ? fails : 42;
}
