// sigcc: the old C that benchmark suites still carry (llvm-test-suite's
// MallocBench, Prolangs-C, Olden, Rodinia): K&R definitions, implicit
// declarations, several function declarators in one declaration, VLA
// parameters sized by earlier ones, "#endif NAME", "*" of a void pointer.
// main returns 42 when every check holds.

static int fails;
#define CHECK(c) do { if (!(c)) fails++; } while (0)

#ifdef NOT_DEFINED
#endif NOT_DEFINED

// K&R: implicit int, an identifier list, then its declarations; a float
// parameter arrives as a double
static scale(n, f, s)
  float f;
  char *s;
{
  return (int)(n * f) + (s[0] - '0');
}

static double half(x) double x; { return x / 2; }

// a prototype in scope keeps a K&R float parameter a float, as gcc and
// clang do (McCat 18-imp): callers that saw it pass a float
static int tenths(float, int *);
static int tenths(f, out) float f; int *out; { *out = (int)(f * 10); return sizeof(f); }

// a lone quote in a skipped block or a #warning is not a character
// constant running on to the next line's quote (miniGMG)
#if 0
#warning it's skipped
#else
#define TAKEN_ELSE 1
#warning the else's branch
#endif

// two function declarators and a variable in one declaration
static int one(void), two(void), three_v = 3;
static int one(void) { return 1; }
static int two(void) { return 2; }

// VLA parameters: the sizes name earlier parameters
static int weigh(int r, int c, int m[r][c]) {
  int s = 0;
  for (int i = 0; i < r; i++)
    for (int j = 0; j < c; j++)
      s += m[i][j] * (i + 1);
  return s + (int)sizeof(m[0]);
}

static int calls_later(void) { return later(20); }
static int later(int x) { return x + 1; }

int main(void) {
  CHECK(scale(4, 2.5, "3") == 13);
  CHECK(half(9) == 4.5);
  int t = 0;
  CHECK(tenths(2.5f, &t) == sizeof(float) && t == 25);
  CHECK(TAKEN_ELSE);
  CHECK(one() + two() + three_v == 6);

  int a[3][4];
  for (int i = 0; i < 3; i++)
    for (int j = 0; j < 4; j++)
      a[i][j] = j;
  CHECK(weigh(3, 4, a) == 6 * 6 + 16);

  CHECK(calls_later() == 21);

  void *p = a;
  CHECK(sizeof(*p) == 1);
  CHECK(&*p == (void *)a);

  return fails ? fails : 42;
}
