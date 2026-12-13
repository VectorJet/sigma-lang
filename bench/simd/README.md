# SIMD benchmarks

Four kernels, each written three ways: Sigma with `simd[T, N]`
(`*_simd.sig`), plain element-by-element Sigma (`*_scalar.sig`), and C
(`*.c`), compiled natively and compared against `clang -O3`. The `simd`
kernels read and write the plain `array[T, 1024]` data with
`load[simd[T, 8], xs, i]` / `store[xs, i, v]` at `i = 0, 8, ...`; their
bounds checks are removed by sigil's range pass (the index is known to be
a multiple of 8 below 1024, so `i <= 1016`).

| kernel | work | what it exercises |
|---|---|---|
| saxpy | y = 0.5·x + y, 1024 f32, ×200000 | load, mul, add, store |
| dot | Σ x·y, 1024 f32, ×200000 | a reduction (lane-wise partial sums) |
| clamp | x > 500 ? x − 499 : x + 500, 1024 i32, ×200000 | compare, select |
| addchk | y = x + y, 1024 i32, ×200000 | Sigma's checked `+` (R010) |

    build/sigc run bench/simd/run.sigs [--runs N] [--core C]

The runner builds every variant for the host, runs each `--runs` times
pinned to one core (`taskset`), keeps the fastest run (the host is noisy),
and checks that all variants of a kernel print the same checksum.

## Results

aarch64 host, one big core, clang 19, 2026-11-10,
fastest of 7 runs, NEON. Times are the hot loop only.

| kernel | sigma simd | sigma scalar | clang -O3 | other C |
|---|---|---|---|---|
| saxpy | 67.7 ms (1.07×) | 394.0 ms (6.25×) | 63.0 ms | |
| dot | 62.5 ms (0.21×) | 321.7 ms (1.10×) | 292.8 ms | -ffast-math: 54.0 ms (0.18×) |
| clamp | 131.3 ms (1.98×) | 373.6 ms (5.65×) | 66.2 ms | |
| addchk | 155.7 ms (2.45×) | 453.0 ms (7.13×) | 63.6 ms (unchecked) | checked: 297.4 ms (4.68×) |

2026-11-12, `load`/`store` kernels (same host; this run's clock was
lower, so compare ratios): saxpy 1.13×, dot 0.22×, clamp 2.00×, addchk
2.42×. Against the earlier `xa as array[simd[T, 8], 128]` view they cost
about 4% on saxpy (index-to-address arithmetic); their checked and
`-C bounds-check=off` builds run at the same speed.

2026-11-12, NEON select fused into one `bsl`/`bit`/`bif`: clamp 1.41×
(from 2.00×); saxpy 1.13×, dot 0.21×, addchk 2.43× unchanged.

2026-11-12, q addresses folded to `[x, #off]` and paired into `ldp`/`stp`:
saxpy 1.00×, dot 0.20×, clamp 1.28×, addchk 2.35×.

Reading them:

- **saxpy** is at clang's speed.
- **dot**: clang -O3 keeps IEEE left-to-right order, so it cannot
  vectorize the sum; `simd` code states the lane-wise reassociation, and
  matches `clang -ffast-math`.
- **clamp** is 1.3x: sigil blends with one `bif` and pairs its loads and
  stores like clang, which still rewrites the kernel to
  `x + (x > 500 ? -499 : 500)` and runs a tighter loop.
- **addchk**: Sigma checks every `+`; checked Sigma `simd` is 1.9x faster
  than checked C (`__builtin_add_overflow`), and 2.45x unchecked C.

Remaining gaps (sigil): loop shape (a test at the top and a jump back
every iteration, where clang rotates the loop), and q addresses on stack
arrays still go through a separate address computation.
