/* sort own|std N: sort N random 64-bit ints; own is the quicksort that the
 * three languages share, std the library's. Prints: ns check. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "clock.h"

static void quick(int64_t *a, int64_t lo, int64_t hi) {
    while (hi - lo > 16) {
        int64_t x = a[lo], y = a[lo + (hi - lo) / 2], z = a[hi - 1];
        int64_t p = x < y ? (y < z ? y : (x < z ? z : x)) : (x < z ? x : (y < z ? z : y));
        int64_t i = lo, j = hi - 1;
        while (i <= j) {
            while (a[i] < p) i++;
            while (a[j] > p) j--;
            if (i <= j) {
                int64_t t = a[i];
                a[i] = a[j];
                a[j] = t;
                i++;
                j--;
            }
        }
        if (j + 1 - lo < hi - i) { quick(a, lo, j + 1); lo = i; }
        else { quick(a, i, hi); hi = j + 1; }
    }
    for (int64_t i = lo + 1; i < hi; i++) {
        int64_t v = a[i], j = i;
        while (j > lo && a[j - 1] > v) { a[j] = a[j - 1]; j--; }
        a[j] = v;
    }
}
static int cmp(const void *a, const void *b) {
    int64_t x = *(const int64_t *)a, y = *(const int64_t *)b;
    return (x > y) - (x < y);
}
int main(int argc, char **argv) {
    if (argc < 3) return 2;
    int64_t n = atoll(argv[2]);
    int64_t *a = malloc(n * 8);
    uint64_t s = 7;
    for (int64_t i = 0; i < n; i++) {
        uint64_t z = (s += 0x9e3779b97f4a7c15u);
        z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9u;
        z = (z ^ (z >> 27)) * 0x94d049bb133111ebu;
        a[i] = (int64_t)((z ^ (z >> 31)) >> 1);
    }
    int64_t t0 = nanos();
    if (!strcmp(argv[1], "own")) quick(a, 0, n);
    else qsort(a, n, 8, cmp);
    int64_t ns = nanos() - t0;
    uint64_t h = 0;
    for (int64_t i = 0; i < n; i++) {
        if (i && a[i - 1] > a[i]) return 1;
        h = h * 31 + (uint64_t)a[i];
    }
    printf("%lld %lld\n", (long long)ns, (long long)(h >> 1));
}
