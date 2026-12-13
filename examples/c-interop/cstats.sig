/*
 * examples/c-interop/cstats.sig — C and Sigma in one program (book 26.4).
 *
 * Statistics over a stream of pseudo-random numbers, split between the
 * two languages without a single hand-written declaration:
 *
 *   examples/c-interop/cstats/stats.h   a C header: structs, an enum, constants,
 *                             static inline functions, function-like macros
 *   internc { ... } below     C that generates the data and classifies it
 *   libc / libm               external C, the only part that needs
 *                             #[unsafe_ffi]
 *
 * sigcc compiles all the C the program owns into the same sigIL as the
 * Sigma code, so a struct crosses the boundary by value and the optimizer
 * sees through both.
 */
use[std::io];
use "cstats/stats.h" as cs; // the header as a module: cs::stats, ...
use[c::math];               // libm, found through sigcc's headers
use[c::string];

// C compiled inside this build. stats_from_lcg and classify are declared by
// the header above, so they are native functions of cs.
internc {
    #include "cstats/stats.h"

    struct stats stats_from_lcg(uint32_t seed, int count) {
        uint32_t x = seed;
        struct stats s = stats_new();
        for (int i = 0; i < count; i++) {
            x = x * 1664525u + 1013904223u;
            double v = (double)(x >> 8) / 16777216.0 * 100.0;
            s = stats_push(s, v);
        }
        return s;
    }

    int classify(double x, double lo, double hi) {
        return x < lo ? BAND_LOW : x < hi ? BAND_MID : BAND_HIGH;
    }
}

// A histogram of the same stream, written in Sigma on top of C's types.
func histogram[seed: i64, count: i64] return[array[i64, 5]] {
    mut buckets: array[i64, 5];
    mut x: i64 = seed;
    over[i = 0 until count] {
        // the same 32-bit recurrence as the C side, kept in range
        set x       = (x * 1664525 + 1013904223) % 4294967296;
        expr v: f64 = ((x >> 8) as f64) / 16777216.0 * 100.0;
        // CLAMP is a C macro, compiled by sigcc: it takes long arguments
        expr b: i64 = cs::CLAMP[((v / cs::BUCKET_WIDTH) as i64), 0, cs::BUCKETS - 1];
        set buckets[b] += 1;
    };
    return buckets;
}

// Calls into libm and libc are external C: the one place the attribute is
// needed.
#[unsafe_ffi]
func stddev[s: cs::stats] return[f64] {
    return math::sqrt[cs::stats_variance[s]];
}

#[unsafe_ffi]
func label_width[name: cstr] return[u64] {
    // nit:ignore[c-idiom] this example shows calling into a C header
    return string::strlen[name];
}

func main[] {
    io::print["cstats: C and Sigma in one program\n\n"];

    // a struct returned by value from C, then folded with C's own inline
    // functions, called as Sigma functions
    expr s = cs::stats_from_lcg[2024, 10000];
    io::print[
        "samples  ",
        s.n,
        "\nmean     ",
        cs::stats_mean[s],
        "\nstddev   ",
        stddev[s],
        "\nmin      ",
        s.min,
        "\nmax      ",
        s.max,
        "\n\n",
    ];

    // Sigma builds a C struct and hands it to C inline functions
    mut t = cs::stats_new[];
    over[v = 1 until 6] {
        set t = cs::stats_push[t, (v as f64)];
    };
    io::print["1..5     mean ", cs::stats_mean[t], "  variance ", cs::stats_variance[t], "\n"];

    // function-like macros are just functions here
    io::print["SQUARE(7) = ", cs::SQUARE[7], "   CLAMP(250, 0, 100) = ", cs::CLAMP[250, 0, 100], "\n\n"];

    // the data classified by C, counted in Sigma
    mut low: i64  = 0;
    mut mid: i64  = 0;
    mut high: i64 = 0;
    mut x: i64    = 2024;
    over[i = 0 until 10000] {
        // the same 32-bit recurrence as the C side, kept in range
        set x       = (x * 1664525 + 1013904223) % 4294967296;
        expr v: f64 = ((x >> 8) as f64) / 16777216.0 * 100.0;
        expr band   = cs::classify[v, 33.0, 66.0];
        if[band == cs::BAND_LOW] {
            set low += 1;
        } elif[band == cs::BAND_MID] {
            set mid += 1;
        } else {
            set high += 1;
        };
    };
    io::print["low/mid/high  ", low, " ", mid, " ", high, "\n\n"];

    // a histogram computed entirely in Sigma, with C's constants and macro
    expr h = histogram[2024, 10000];
    over[b = 0 until cs::BUCKETS] {
        io::print["  [", b * 20, ", ", b * 20 + 20, ")  ", h[b], "\n"];
    };

    expr name: cstr = "histogram";
    io::print["\nlabel width of \"histogram\": ", label_width[name], "\n"];
}
