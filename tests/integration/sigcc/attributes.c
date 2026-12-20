// GNU attributes that change what a program does. sigcc used to skip all
// but packed, aligned (on types) and vector_size.

#include <stdint.h>
#include <string.h>

static int fails;
#define CHECK(c) do { if (!(c)) fails++; } while (0)

// ── constructor: before main, in the order of the priorities ──────────
static char order[8];
static int norder;
static void note(char c) { order[norder++] = c; }

__attribute__((constructor)) static void c_last(void) { note('d'); }
__attribute__((constructor(300))) static void c300(void) { note('c'); }
static void c101(void) __attribute__((__constructor__(101)));
static void c101(void) { note('a'); }
static void __attribute__((constructor(200), unused)) c200(void) { note('b'); }
__attribute__((destructor)) static void at_exit(void) { note('z'); }

// ── weak ──────────────────────────────────────────────────────────────
extern int nobody(int) __attribute__((weak));
extern __attribute__((weak)) int no_data;
int __attribute__((weak)) fallback(void) { return 7; }
int weak_var __attribute__((weak)) = 8;
static int (*weakp)(int) = nobody;

// ── section, with the linker's bounds ─────────────────────────────────
typedef struct { const char *name; int v; } Entry;
#define ENTRY(n, v) static const Entry ent_##n \
  __attribute__((section("my_entries"), used)) = {#n, v}
ENTRY(one, 1);
ENTRY(two, 2);
static const Entry __attribute__((used)) ent_three __attribute__((section("my_entries"))) = {"three", 3};
extern const Entry __start_my_entries[], __stop_my_entries[];

__attribute__((section("my_text"), noinline)) static int in_text(int x) { return x * 3; }
extern const char __start_my_text[], __stop_my_text[];
static int bss_in_sec __attribute__((section("my_zero")));
extern int __start_my_zero[], __stop_my_zero[];

// ── aligned, packed, mode ─────────────────────────────────────────────
static char pad1 = 1;
static char big[3] __attribute__((aligned(64)));
static _Alignas(32) char big2 = 2;
typedef int A16 __attribute__((aligned(16)));
typedef struct { char c; int i __attribute__((packed)); char d; A16 a; } Mem;
typedef struct { char c; int i __attribute__((aligned(16))); } Mem2;
typedef int Wide __attribute__((mode(DI)));
typedef unsigned Byte __attribute__((__mode__(__QI__)));

static int __attribute__((noinline)) is_aligned(void *p, int n) {
  return ((uintptr_t)p & (n - 1)) == 0;
}

static int by_value(Mem m) { return m.c + m.i + m.d + m.a; }
static int (*volatile by_valuep)(Mem) = by_value;

static void __attribute__((noinline)) locals(int n) {
  char a;
  int b[3] __attribute__((aligned(64)));
  _Alignas(32) char c;
  A16 d = n;
  for (int i = 0; i < 3; i++)
    b[i] = n + i;
  a = c = n;
  CHECK(is_aligned(b, 64) && is_aligned(&c, 32) && is_aligned(&d, 16));
  CHECK(b[0] + b[1] + b[2] == 3 * n + 3 && a == n && c == n && d == n);
}

int main(void) {
  CHECK(!strcmp(order, "abcd"));

  CHECK(!nobody && !&no_data && !weakp);
  if (nobody)
    CHECK(nobody(1));
  CHECK(fallback() == 7 && weak_var == 8);

  int sum = 0, n = 0;
  for (const Entry *e = __start_my_entries; e < __stop_my_entries; e++, n++)
    sum += e->v;
  CHECK(n == 3 && sum == 6);
  CHECK(in_text(5) == 15);
  CHECK((const char *)in_text >= __start_my_text && (const char *)in_text < __stop_my_text);
  int *volatile zero = &bss_in_sec; // two names for one address
  CHECK(zero == __start_my_zero && bss_in_sec == 0);

  CHECK(is_aligned(big, 64) && is_aligned(&big2, 32) && pad1 == 1 && big2 == 2);
  CHECK(sizeof(Mem) == 32 && (char *)&((Mem *)0)->i - (char *)0 == 1);
  CHECK(sizeof(Mem2) == 32 && sizeof(Wide) == 8 && sizeof(Byte) == 1);
  CHECK((Byte)-1 == 255);
  Mem m = {1, 2, 3, 4};
  CHECK(by_valuep(m) == 10);
  locals(5);
  locals(9);
  return fails ? fails : 42;
}
