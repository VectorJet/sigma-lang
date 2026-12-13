#include <stdio.h>
#include <time.h>
static long long nanos(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1000000000LL + t.tv_nsec; }
float xa[1024], ya[1024];
int main(void) {
    for (int i = 0; i < 1024; i++) { xa[i] = (float)(i % 17) * 0.25f; ya[i] = (float)(i % 5); }
    long long t0 = nanos();
    for (int r = 0; r < 200000; r++) {
        for (int i = 0; i < 1024; i++) ya[i] = xa[i] * 0.5f + ya[i];
        __asm__ volatile("" ::: "memory");
    }
    long long ns = nanos() - t0;
    double sum = 0; for (int i = 0; i < 1024; i++) sum += ya[i];
    printf("sum %.1f ns %lld\n", sum, ns);
}
