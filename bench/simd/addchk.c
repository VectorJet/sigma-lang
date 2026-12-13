#include <stdio.h>
#include <stdlib.h>
#include <time.h>
static long long nanos(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1000000000LL + t.tv_nsec; }
int xa[1024], ya[1024];
int main(void) {
    for (int i = 0; i < 1024; i++) { xa[i] = i % 3; ya[i] = 0; }
    long long t0 = nanos();
    for (int r = 0; r < 200000; r++) {
#ifdef CHECKED
        for (int i = 0; i < 1024; i++) if (__builtin_add_overflow(xa[i], ya[i], &ya[i])) abort();
#else
        for (int i = 0; i < 1024; i++) ya[i] = xa[i] + ya[i];
#endif
        __asm__ volatile("" ::: "memory");
    }
    long long ns = nanos() - t0;
    long long sum = 0; for (int i = 0; i < 1024; i++) sum += ya[i];
    printf("sum %lld ns %lld\n", sum, ns);
}
