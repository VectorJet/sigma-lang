// sigcc: old sources in Latin-1 (llvm-test-suite's consumer-lame): a raw
// byte >= 0x80 in a character constant is that byte, as gcc reads it, and
// in a wide literal stands for itself; also __has_include. This file is
// deliberately not UTF-8. main returns 42 when every check holds.
#if !__has_include(<stddef.h>) || __has_include(<no/such/header.h>)
#error "__has_include"
#endif
#ifndef __has_include
#error "__has_include is not defined"
#endif
#if __has_include("oldstyle.c")
#define NEXT_TO_ME 1
#endif
#include <stddef.h>

static int fails;
#define CHECK(c) do { if (!(c)) fails++; } while (0)

int main(void) {
  char c = 'ÿ';
  CHECK(c == (char)0xff);
  CHECK('é' == (int)(char)0xe9);
  wchar_t w[] = L"été";
  CHECK(w[0] == 0xe9 && w[1] == 't' && w[2] == 0xe9 && w[3] == 0);
  CHECK(sizeof "é" == 2);
#ifdef NEXT_TO_ME
  return fails ? fails : 42;
#else
  return 1;
#endif
}
