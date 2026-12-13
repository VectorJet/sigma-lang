#include <stdio.h>
#include <time.h>
static long long nanos(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1000000000LL + t.tv_nsec; }
int xa[1024];
int main(void) {
    for (int i = 0; i < 1024; i++) xa[i] = (i * 37) % 1000;
    long long t0 = nanos();
    for (int r = 0; r < 200000; r++) {
        for (int i = 0; i < 1024; i++) { int x = xa[i]; xa[i] = x > 500 ? x - 499 : x + 500; }
        __asm__ volatile("" ::: "memory");
    }
    long long ns = nanos() - t0;
    long long sum = 0; for (int i = 0; i < 1024; i++) sum += xa[i];
    printf("sum %lld ns %lld\n", sum, ns);
}
