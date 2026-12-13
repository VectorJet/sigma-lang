#include <stdio.h>
#include <time.h>
static long long nanos(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1000000000LL + t.tv_nsec; }
float xa[1024], ya[1024];
int main(void) {
    for (int i = 0; i < 1024; i++) { xa[i] = (float)(i % 7) * 0.5f; ya[i] = (float)(i % 3); }
    double total = 0;
    long long t0 = nanos();
    for (int r = 0; r < 200000; r++) {
        float acc = 0;
        for (int i = 0; i < 1024; i++) acc += xa[i] * ya[i];
        total += acc;
        __asm__ volatile("" ::: "memory");
    }
    long long ns = nanos() - t0;
    printf("sum %.1f ns %lld\n", total, ns);
}
