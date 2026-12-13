#include <stdint.h>

extern void *alloca(unsigned long);

static int sum_1d(int n, int seed) {
  int a[n];
  for (int i = 0; i < n; i++)
    a[i] = seed + i;
  int s = 0;
  for (int i = 0; i < n; i++)
    s += a[i];
  return s + (int)sizeof(a);
}

static int sum_2d(int r, int c) {
  int m[r][c];
  int (*p)[c] = m;
  for (int i = 0; i < r; i++)
    for (int j = 0; j < c; j++)
      p[i][j] = i + j;
  int s = 0;
  for (int i = 0; i < r; i++)
    for (int j = 0; j < c; j++)
      s += m[i][j];
  return s + (int)(sizeof(m) == (unsigned long)(r * c) * sizeof(int));
}

int main(void) {
  int v1 = sum_1d(3, 1); /* (1+2+3) + 12 = 18 */
  int v2 = sum_2d(2, 3); /* (0+1+2 + 1+2+3) + 1 = 10 */

  int loop_sum = 0;
  for (int k = 1; k <= 3; k++) {
    int local = k;
    int t[k];
    for (int j = 0; j < k; j++)
      t[j] = local;
    loop_sum += t[k - 1];
  } /* 1 + 2 + 3 = 6 */

  char *dyn = (char *)alloca(16);
  dyn[0] = 5;
  dyn[15] = 3;
  int v3 = dyn[0] + dyn[15]; /* 8 */

  return (v1 + v2 + loop_sum + v3 == 42) ? 42 : 1;
}
