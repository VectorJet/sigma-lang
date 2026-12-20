// volatile: every access in the source is an access at run time (C11
// 5.1.2.3, 6.7.3p7). sigcc used to ignore the qualifier. What can be seen
// from inside a program: locals after longjmp, and objects a signal handler
// changes while the code only reads them.

#include <setjmp.h>
#include <signal.h>
#include <string.h>
#include <sys/time.h>
#include <unistd.h>

static int fails;
#define CHECK(c) do { if (!(c)) fails++; } while (0)

// ── a local changed between setjmp and longjmp ────────────────────────
static jmp_buf env;
static void __attribute__((noinline)) boom(void) { longjmp(env, 1); }

static int after_jump(void) {
  volatile int x = 1;
  volatile double d = 1.5;
  if (!setjmp(env)) {
    x = 2;
    d = 2.5;
    boom();
  }
  return x == 2 && d == 2.5;
}

static int param_after_jump(volatile int x) {
  if (!setjmp(env)) {
    x++;
    boom();
  }
  return x;
}

// ── read twice, changed in between by a timer's handler ───────────────
typedef struct S S;
// the volatile version is named before the struct is complete
static volatile S *early;
struct S {
  int a;
  struct { int in; };
  volatile S *next;
  int arr[4];
  unsigned f : 3, g : 5;
  struct { long x, y; } sub;
};

static volatile sig_atomic_t flag;
static S shared;
static volatile int *volatile where = &shared.arr[2];

// fires every 5 ms; a loop that never sees the change is ended here
static int fires;
static void handler(int sig) {
  (void)sig;
  if (++fires > 400)
    _exit(1);
  flag = 1;
  shared.a = shared.in = shared.arr[2] = 1;
  shared.g = 9;
  shared.sub.y = 1;
}

// a loop that only ends when the handler has run
static void spin(volatile S *p, int which) {
  memset(&shared, 0, sizeof shared);
  flag = 0;
  fires = 0;
  signal(SIGALRM, handler);
  struct itimerval t = {{0, 5000}, {0, 5000}};
  setitimer(ITIMER_REAL, &t, 0);
  switch (which) {
  case 0: while (!flag); break;
  case 1: while (!p->a); break;
  case 2: while (!p->in); break;
  case 3: while (!p->arr[2]); break;
  case 4: while (p->g != 9); break;
  case 5: while (!p->sub.y); break;
  case 6: while (!*where); break;
  }
  memset(&t, 0, sizeof t);
  setitimer(ITIMER_REAL, &t, 0);
}

// ── values ────────────────────────────────────────────────────────────
typedef struct { char c; short s; float f; double d; void *p; } Mix;
typedef struct { long a, b, c; } Big;
typedef union { int i; float f; } U;

static int __attribute__((noinline)) sum(Big b) { return b.a + b.b + b.c; }
static volatile int vret(volatile int x) { return x + 1; }

static void values(void) {
  volatile Mix m = {1, -2, 0.5f, 0.25, &fails};
  CHECK(m.c == 1 && m.s == -2 && m.f == 0.5f && m.d == 0.25 && m.p == &fails);
  Mix n = m;
  CHECK(n.s == -2 && n.d == 0.25);
  n.s = 7;
  m = n;
  CHECK(m.s == 7);

  volatile Big b = {1, 2, 3}, b2;
  CHECK(sum(b) == 6);
  Big c = b2 = b;
  CHECK(c.c == 3 && b2.b == 2);

  volatile U u;
  u.f = 1.0f;
  CHECK(u.i == 0x3f800000);

  volatile unsigned char k = 250;
  k += 10;
  CHECK(k == 4 && k++ == 4 && ++k == 6 && k-- == 6);
  int r = (k = 300);
  CHECK(r == 44);

  volatile int a[3] = {1, 2};
  int t = 0;
  for (volatile int i = 0; i < 3; i++)
    t += a[i];
  CHECK(t == 3 && vret(4) == 5);

  // mixed with ordinary accesses to the same object
  int x = 1;
  *(volatile int *)&x = 2;
  CHECK(x == 2);
  x = 3;
  CHECK(*(volatile int *)&x == 3);

  volatile __int128 w = 1;
  w <<= 70;
  CHECK((long)(w >> 64) == 64);
  _Static_assert(_Generic(&x, int *: 1, default: 0), "unqualified");
}

int main(void) {
  CHECK(after_jump());
  CHECK(param_after_jump(4) == 5);
  early = &shared;
  early->next = early;
  CHECK(early->next->next == &shared);
  spin(&shared, 0);
  for (int k = 1; k <= 6; k++)
    spin(early, k);
  values();
  return fails ? fails : 42;
}
