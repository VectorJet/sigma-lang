#include <stdint.h>

_Static_assert(sizeof(int) == 4, "int is 32 bits");
_Static_assert((6 * 7) == 42, "file-scope arithmetic");
_Static_assert((1u << 4) == 16u, "file-scope shifts");

typedef struct { int x; double y; } pt;
typedef struct { long a, b, c, d; } big;
struct flags { unsigned r : 1; unsigned w : 1; unsigned mode : 3; int sv : 4; };
union u { int i; float f; };
struct asserted_members {
  _Static_assert(sizeof(long) >= 4, "struct member-list assertion");
  int value;
};
union asserted_union {
  _Static_assert(sizeof(int) == 4, "union member-list assertion");
  int value;
};
enum color { RED, GREEN = 5, BLUE };

static int counter;
static const char greeting[] = "hello";
const char *names[] = { "zero", "one", "two" };
int table[5] = { 1, 2, 3, 4, 5 };

static pt make_pt(int x, double y) { pt p = { x, y }; return p; }
static big make_big(long k) { big b = { k, k + 1, k + 2, k + 3 }; return b; }
static long sum_big(big b) { return b.a + b.b + b.c + b.d; }
static int fact(int n) { return n <= 1 ? 1 : n * fact(n - 1); }
static int twice(int v) { return v * 2; }
static int apply(int (*f)(int), int v) { return f(v); }
static int slen(const char *s) { const char *p = s; while (*p) p++; return (int)(p - s); }

static int classify(int c) {
  switch (c) {
  case 0: return 10;
  case 1 ... 3: return 20;
  case 7: break;
  default: return 30;
  }
  return 40;
}

uint32_t crc32_update(uint32_t crc, const uint8_t *buf, uint64_t len) {
  crc = ~crc;
  for (uint64_t i = 0; i < len; i++) {
    crc ^= buf[i];
    for (int k = 0; k < 8; k++)
      crc = (crc >> 1) ^ (0xEDB88320u & -(crc & 1));
  }
  return ~crc;
}

int main(void) {
  _Static_assert(sizeof(char) == 1, "block-scope assertion");
  _Static_assert((9 % 4) == 1, "block-scope remainder");
  for (_Static_assert(1, "for-initializer assertion"); 0; ) { }
  int ok = 0;
  pt p = make_pt(3, 1.5);
  if (p.x == 3 && p.y > 1.0 && p.y < 2.0) ok |= 1;
  big b = make_big(10);
  if (sum_big(b) == 46) ok |= 2;
  if (fact(5) == 120) ok |= 4;
  if (apply(twice, 21) == 42) ok |= 8;
  if (slen(greeting) == 5 && slen(names[2]) == 3) ok |= 16;
  int s = 0;
  for (int i = 0; i < 5; i++) s += table[i];
  if (s == 15) ok |= 32;
  struct flags f = {0};
  f.r = 1; f.mode = 5; f.sv = -3;
  if (f.r == 1 && f.w == 0 && f.mode == 5 && f.sv == -3) ok |= 64;
  union u uu; uu.f = 1.0f;
  if (uu.i == 0x3f800000) ok |= 128;
  if (classify(0) == 10 && classify(2) == 20 && classify(7) == 40 && classify(9) == 30) ok |= 256;
  unsigned char c = 250; c += 10;
  short sh = -5; unsigned u = 7u / 2u; long sl = -7 >> 1;
  if (c == 4 && sh * 2 == -10 && u == 3 && sl == -4) ok |= 512;
  int n = 0;
  do { n++; } while (n < 3);
  if (n != 3) goto bad;
  ok |= 1024;
bad:
  counter++; counter += 2;
  if (counter == 3 && BLUE == 6 && sizeof(pt) == 16) ok |= 2048;
  int arr[4] = {4, 3, 2, 1};
  int *q = &arr[3];
  if (q - arr == 3 && *(q - 1) == 2 && (0 || q[-3] == 4)) ok |= 4096;
  const uint8_t data[] = "123456789";
  if (crc32_update(0, data, 9) == 0xCBF43926u) ok |= 8192;
  double d = 7.0; float fl = (float)d / 2.0f; long cv = (long)(d * 3.0);
  if (fl == 3.5f && cv == 21 && -d < 0) ok |= 16384;
  return ok == 32767 ? 42 : ok % 256;
}
