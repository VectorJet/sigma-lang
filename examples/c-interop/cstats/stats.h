/* examples/c-interop/cstats/stats.h — a small C library for examples/c-interop/cstats.sig.
 *
 * Nothing here is declared twice: Sigma reads this header with sigcc and
 * the declarations arrive as typed Sigma entities.
 *   - structs and enums keep C's layout;
 *   - the static inline functions and the function-like macros are compiled
 *     by sigcc and called like Sigma functions;
 *   - stats_from_lcg and classify are defined by the internc block in
 *     cstats.sig, so they are native too. */
#ifndef CSTATS_H
#define CSTATS_H

#include <stdint.h>

#define BUCKETS 5
#define BUCKET_WIDTH 20.0

#define SQUARE(x) ((x) * (x))
#define CLAMP(x, lo, hi) ((x) < (lo) ? (lo) : (x) > (hi) ? (hi) : (x))

enum band { BAND_LOW, BAND_MID, BAND_HIGH };

struct stats {
    int64_t n;
    double sum;
    double sumsq;
    double min;
    double max;
};

static inline struct stats stats_new(void) {
    struct stats s = { 0, 0.0, 0.0, 1e300, -1e300 };
    return s;
}

static inline struct stats stats_push(struct stats s, double x) {
    s.n += 1;
    s.sum += x;
    s.sumsq += SQUARE(x);
    if (x < s.min) s.min = x;
    if (x > s.max) s.max = x;
    return s;
}

static inline double stats_mean(struct stats s) {
    return s.n ? s.sum / (double)s.n : 0.0;
}

static inline double stats_variance(struct stats s) {
    double m = stats_mean(s);
    return s.n ? s.sumsq / (double)s.n - SQUARE(m) : 0.0;
}

/* defined in cstats.sig's internc block */
struct stats stats_from_lcg(uint32_t seed, int count);
int classify(double x, double lo, double hi);

#endif
