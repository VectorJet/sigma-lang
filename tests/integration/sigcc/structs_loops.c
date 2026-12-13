// sigcc: small structs passed and returned as one integer register (the
// C ABI on amd64, arm64 and rv64), inlined functions returning structs,
// struct locals split into registers (sigil sroa.c), widened loop
// counters (licm.c) and shrink-wrapped early returns. main returns 42
// when every check holds.
#include <stdio.h>
#include <string.h>

static int fails;
#define CHECK(c) do { if (!(c)) fails++; } while (0)

typedef struct { unsigned type:3, val:29; } Ref;
typedef struct { short a, b; } P2;
typedef struct { int x; char c; } P8;
typedef struct { char *s; } PS;
typedef union { int i; unsigned char b[4]; } U4;
typedef struct { char c; } P1;
typedef struct { unsigned long lo, hi; char set, nowrap, tz; } Rng;
typedef struct { int a[3]; } A3;

static Ref mkref(int t, int v) { Ref r = {t, v}; return r; }
static int req(Ref a, Ref b) { return a.type == b.type && a.val == b.val; }
P2 swap(P2 p) { P2 q = {p.b, p.a}; return q; }
P8 bump(P8 p, int k) { p.x += k; p.c++; return p; }
PS id(PS p) { return p; }
U4 flip(U4 u) { u.b[0] ^= 0xff; return u; }
P1 inc(P1 p) { p.c++; return p; }
// the ninth and tenth arguments go on the stack
long many(long a, long b, long c, long d, long e, long f, long g, long h, P8 p, Ref r) {
  return a + b + c + d + e + f + g + h + p.x + p.c + r.val;
}

static Rng exact(unsigned long v) { Rng r = {v, v, 1, 0, 0}; return r; }
static Rng top(int w) { Rng r = {0, w ? ~0ul : 0xffffffff, 1, 0, 0}; return r; }
static Rng join(Rng a, Rng b) {
  if (!a.set)
    return b;
  if (!b.set)
    return a;
  Rng r = a;
  if (b.lo < r.lo)
    r.lo = b.lo;
  if (b.hi > r.hi)
    r.hi = b.hi;
  return r;
}
static A3 mk3(int x) { A3 v = {{x, x + 1, x + 2}}; return v; }

typedef struct { unsigned n; long *t; } V;
static long sum_u(V *v) { long s = 0; for (unsigned i = 0; i < v->n; i++) s += v->t[i] * (i + 1); return s; }
static long sum_s(long *a, int n) { long s = 0; for (int i = 3; i < n; i++) s += a[i] ^ i; return s; }
static unsigned stop_at(unsigned n) { unsigned i; for (i = 0; i < n; i++) if (i == 77) break; return i; }

// calls through a pointer the inliner cannot see into: the frame is set
// up only past the early return
static long work(long *p, long n) { return n > 0 ? *p + n : 0; }
static long (*volatile wp)(long *, long) = work;
static long early(long *p, long n) {
  if (!p || n <= 0)
    return -1;
  long a = wp(p, n), b = wp(p + 1, n - 1), c = wp(p, a + b);
  return a * b + c;
}

int main(void) {
  Ref r = mkref(5, 12345), s = mkref(5, 12345), t = mkref(4, 12345);
  CHECK(req(r, s) && !req(r, t) && r.type == 5 && r.val == 12345);
  P2 p = swap((P2){-3, 7});
  CHECK(p.a == 7 && p.b == -3);
  P8 q = bump((P8){40, 'a'}, 2);
  CHECK(q.x == 42 && q.c == 'b');
  CHECK(!strcmp(id((PS){"hey"}).s, "hey"));
  CHECK(flip((U4){.i = 0x01020304}).i == 0x010203fb);
  CHECK(inc((P1){'y'}).c == 'z');
  CHECK(many(1, 2, 3, 4, 5, 6, 7, 8, q, r) == 12521);

  Rng j = join(exact(5), exact(9)), tp = top(0), z = join(tp, (Rng){0});
  CHECK(j.lo == 5 && j.hi == 9 && j.set && tp.hi == 0xffffffff && z.hi == 0xffffffff);
  A3 a3 = mk3(7);
  CHECK(a3.a[0] == 7 && a3.a[1] == 8 && a3.a[2] == 9);

  long arr[300];
  for (int i = 0; i < 300; i++)
    arr[i] = i * 7 - 1000;
  V v = {300, arr}, empty = {0, NULL};
  CHECK(sum_u(&v) == 17849300 && sum_u(&empty) == 0);
  CHECK(sum_s(arr, 300) == 9670 && sum_s(arr, 2) == 0);
  CHECK(stop_at(50) == 50 && stop_at(1000) == 77);

  long x[4] = {5, 6, 7, 8};
  CHECK(early(NULL, 3) == -1 && early(x, 0) == -1 && early(x, 3) == 85);
  return fails ? fails : 42;
}
