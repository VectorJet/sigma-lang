/*
 * examples/basics/billion.sig — how long a billion nested-loop iterations take.
 *
 * Three nested loops of 1000 each: 1000 x 1000 x 1000 = 1,000,000,000
 * iterations. Each iteration folds the three counters into a serial 32-bit
 * LCG checksum, so an optimizer cannot collapse the loops into a closed
 * form and the arithmetic never overflows. std/time's monotonic clock times
 * the run from inside the program.
 *
 * build.sig builds it in release mode for every target (`build/sigc --build`, or
 * one target at a time), so time that binary:
 *
 *     build/sigc --build billion_aarch64
 *     ./build/sigma/aarch64/billion
 */
use[std::io];
use[std::time];

const SIDE: i64       = 1000;
const ITERATIONS: i64 = SIDE * SIDE * SIDE;

func main[] {
    mut checksum: u64 = 0;

    expr t0 = time::nanos[];
    limit[i = 0][i < SIDE][i += 1] {
        limit[j = 0][j < SIDE][j += 1] {
            limit[k = 0][k < SIDE][k += 1] {
                set checksum = (checksum * 1664525 + (i as u64) + (j as u64) + (k as u64)) & 4294967295;
            };
        };
    };
    expr ns = time::nanos[] - t0;

    io::print[
        "nested loops  ",
        SIDE,
        " x ",
        SIDE,
        " x ",
        SIDE,
        " = ",
        ITERATIONS,
        " iterations\nchecksum      ",
        checksum,
        "\nelapsed       ",
        ns,
        " ns; ms ",
        (ns as f64) / 1000000.0,
        "; s ",
        (ns as f64) / 1000000000.0,
        "\nper iteration ",
        (ns as f64) / (ITERATIONS as f64),
        " ns\n",
    ];
}
