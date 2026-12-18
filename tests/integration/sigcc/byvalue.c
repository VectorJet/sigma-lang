// sigcc: aggregates by value (llvm-test-suite's FreeBench mason). A struct
// over 16 bytes goes by reference to a copy; sigil passes a slot in place
// when nothing else sees it (arm64/abi.c argslot), so a callee's changes to
// its parameter must still stay its own. Also: a pointer field set on one
// path of a memset struct (an SSA phi of 0 and a pointer, S071), and dead
// statics that call each other are not emitted (their callees inline).
// main returns 42 when every check holds.
#include <string.h>

typedef struct { int a, b, c, d, e, f, g, h, i; } P;

static int fails;
#define CHECK(c) do { if (!(c)) fails++; } while (0)

static int m[18] = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 0};

// changes its own copy
static int clobber(P p) {
  int s = p.a + p.i;
  p.a = 100;
  p.i = 200;
  return s + p.a + p.i;
}

static P perm(P p) {
  P q;
  q.a = m[p.a]; q.b = m[p.b]; q.c = m[p.c]; q.d = m[p.d]; q.e = m[p.e];
  q.f = m[p.f]; q.g = m[p.g]; q.h = m[p.h]; q.i = m[p.i];
  return q;
}

static int sum(P p) {
  return p.a + p.b + p.c + p.d + p.e + p.f + p.g + p.h + p.i;
}

// dead: only each other call them
static int deadu(P p, int n);
static int deadd(P p, int n) { return n ? deadu(perm(p), n - 1) : 0; }
static int deadu(P p, int n) { return n ? deadd(perm(p), n - 1) : 1; }

// called through these, so no call is inlined
static int (*volatile clobberp)(P) = clobber;
static int (*volatile sump)(P) = sum;

typedef struct { void *p; int op; void *q[2]; long a; } I;

static void fill(I *out, int n, long *v, void **ty) {
  I t;
  for (int k = 0; k < n; k++) {
    memset(&t, 0, sizeof t);
    t.op = 3;
    if (v[k] > 4)
      t.q[0] = ty[k];
    out[k] = t;
  }
}

int main(void) {
  P p = {1, 2, 3, 4, 5, 6, 7, 8, 9};
  int r = 0;
  // the same slot rebuilt for each call: each callee sees p, not the last
  // callee's changes
  for (int k = 0; k < 3; k++) {
    p.b = k;
    r += clobberp(p);
  }
  CHECK(r == 3 * (1 + 9 + 300));
  CHECK(p.a == 1 && p.i == 9);
  // a returned struct passed straight on
  CHECK(sump(perm(p)) == 2 + 3 + 4 + 5 + 6 + 7 + 8 + 9 + 10);
  CHECK(sump(perm(perm(p))) == 3 + 4 + 5 + 6 + 7 + 8 + 9 + 10 + 11);

  I o[3];
  long v[3] = {1, 9, 2};
  void *ty[3] = {&v[0], &v[1], &v[2]};
  fill(o, 3, v, ty);
  CHECK(o[0].op == 3 && o[0].q[0] == 0 && o[0].q[1] == 0);
  CHECK(o[1].q[0] == &v[1] && o[1].p == 0);
  CHECK(o[2].q[0] == 0);
  return fails ? fails : 42;
}
