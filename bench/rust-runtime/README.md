# Sigma vs Rust: rustc-perf runtime benchmarks

Rust's own runtime benchmark suite is rustc-perf's
`collector/runtime-benchmarks`. These are Sigma ports of the groups that
need no third-party crate (or whose crate has a Sigma std counterpart),
timed against the unmodified Rust originals.

    sigc run bench/rust-runtime/fetch.sigs      # once: build/external/rustc-perf (gitignored), pinned
    sigc run bench/rust-runtime/run.sigs [CORE] # default core 7

`run.sigs` builds each Rust group with `cargo build --release` (benchlib
harness, its JSON output) and each port with `sigc --whole -O2` (one sigIL file, so std code can be inlined, as Rust monomorphises std into the crate). It runs both pinned
with `taskset` and reports the fastest wall time per benchmark. Each side
gets 1 warm-up and 3 timed runs, with setup outside the timed region as in
benchlib. Every port prints a checksum, and the checksums were compared
with the Rust results.

## Ports

| group | benchmarks | how close the port is |
|---|---|---|
| nbody | nbody_5k | Same algorithm and layout (AoS positions, new vectors each step) |
| hashmap | insert/remove/find/find_misses/iterate 1m | Rust: hashbrown + FxHash. Sigma: std hashmap (groups of 8 control bytes as hashbrown's portable build, FxHash multiplier for integer keys). Same key counts, including hashbrown's `capacity()` of 1835008 |
| fmt | fmt-write-str, fmt-debug-derive | std::fmt brace formatting into a presized Buffer. Debug goes through `fmt::debug::write_struct`, because Sigma has no derive |
| parsing | nom-json | Rust: nom JSON parser into an enum tree. Sigma: std::encoding::json into a document. Same input (events ×100) |
| text-search | regex-search-1, regex-capture-1 | Rust: regex crate. Sigma: std::text::regex (lazy DFA). Match counts verified (53656, 14060) |
| raytracer | raytracer | Line-for-line port, f32. `dyn Material` becomes a tag switch. Pixel checksum identical (51145036) |

Not ported:

- arc-rc: Sigma has no single-threaded Rc. `sync::shared` allocates one page per block, which is not comparable.
- bufreader: needs snappy.
- compression: needs brotli.
- css: needs lightningcss.
- svg: needs resvg.
- nes: needs the pinky emulator.

## Results

2026-12-23, aarch64 host, one big core. CPU-bound benchmarks in millions of
cycles, fastest of 7. hashmap waits for memory and the clock drifts, so it is
in ms: remove, find and misses are medians of 50 runs, the ratio the median
over pairs of adjacent runs (90% interval in brackets); insert and iterate are
medians of 30 runs in random order.

| benchmark | rust | sigma | ratio |
|---|---:|---:|---:|
| nbody_5k | 3594 | 3779 | 1.05× |
| fmt-write-str | 899 | 907 | 1.01× |
| fmt-debug-derive | 413 | 403 | 0.97× |
| nom-json | 614 | 501 | 0.82× |
| regex-search-1 | 16.9 | 17.5 | 1.04× |
| regex-capture-1 | 62.2 | 58.7 | 0.94× |
| raytracer | 1935 | 2053 | 1.06× |
| hashmap_insert_1m | 104.2 ms | 63.4 ms | 0.61× (0.56–0.65) |
| hashmap_remove_1m | 151.3 ms | 154.5 ms | 1.05× (1.04–1.07) |
| hashmap_find_1m | 106.6 ms | 102.6 ms | 1.00× (0.98–1.02) |
| hashmap_find_misses_1m | 31.2 ms | 31.2 ms | 1.08× (0.97–1.13) |
| hashmap_iterate_1m | 4.5 ms | 4.3 ms | 0.95× (0.94–0.95) |

The hashmap port reserves its table first, as Rust's `with_capacity` does. A
map grown from empty has its pages in another physical order, which alone made
hashmap_remove_1m about 1.2× (median of 32 runs, 1.12× with `reserve`).

## Earlier results

aarch64 host, pinned to one big core, fastest of 3 runs, rustc 1.99.0.

| benchmark | rust | sigma 2026-11-28 (dfaa92a6) | sigma + inliner, hw sqrt |
|---|---:|---:|---:|
| nbody_5k | 2622.6 ms | 4568.6 ms (1.74×) | 3004.4 ms (1.14×) |
| hashmap_insert_1m | 114.4 ms | 230.7 ms (1.91×) | 246.3 ms (2.15×) |
| hashmap_remove_1m | 167.6 ms | 294.3 ms (1.85×) | 274.5 ms (1.63×) |
| hashmap_find_1m | 122.1 ms | 337.6 ms (2.85×) | 299.5 ms (2.45×) |
| hashmap_find_misses_1m | 37.9 ms | 403.9 ms (12.33×) | 325.6 ms (8.56×) |
| hashmap_iterate_1m | 4.5 ms | 65.0 ms (14.35×) | 49.3 ms (10.93×) |
| fmt-write-str | 667.1 ms | 10967.9 ms (16.40×) | 9502.0 ms (14.24×) |
| fmt-debug-derive | 308.6 ms | 3586.8 ms (11.68×) | 3217.8 ms (10.42×) |
| nom-json | 460.0 ms | 1081.7 ms (2.35×) | 909.6 ms (1.97×) |
| regex-search-1 | 12.3 ms | 6218.3 ms (498.70×) | 4347.5 ms (350.88×) |
| regex-capture-1 | 45.5 ms | 7631.0 ms (167.26×) | 5332.9 ms (117.07×) |
| raytracer | 1446.7 ms | 12100.4 ms (8.34×) | 3389.9 ms (2.34×) |

The middle column is the first run: separate compilation, sigil inlining only single-block leaf functions defined earlier in the file. For the last column:

- sigil parses each sigIL file callees first, in a post-order of the call graph. The parser's questions about what was "defined already" still get their answers from the original order.
- sigil inlines multi-block callees: checked arithmetic adds a panic branch to almost every accessor.
- sigil inlines callees that return an aggregate, through a `retc` and a stack slot moved into the caller's entry.
- Copies no longer count toward the size limits.
- `std::core::math::sqrt` uses the hardware instruction on x86_64, aarch64 and riscv64.

### Where the time went (perf, those runs)

- **No inlining of small functions** (first run; mostly fixed, see above). In raytracer, the V3 helpers `scale`, `add`, `sub` and `dot` are about 36% of samples as out-of-line calls. In hashmap, `state_at` (a one-byte load) is 39%. Rust inlines all of these.
- **hashmap.** Every probe calls `hash_fn` and `eq_fn` through a function pointer and reads the state byte through an `@unsafe op` call. Misses and iteration walk the state array one call per slot, while hashbrown checks a group of 16 control bytes at once.
- **fmt.** `std.core.bytes.copy` is 20% of samples. It is a byte loop, not memcpy. Kernel time is also high. Each `{}` goes through the `any` erasure, `default_spec` and `write_value_at`, about 4 µs per formatted line.
- **regex** (table above; fixed 2026-12-20). A backtracking matcher retries from every start byte and resets its captures vector each time. The Rust regex crate uses a literal prefilter plus a lazy DFA. The 500× gap was algorithmic, not codegen. std::text::regex now does the same: regex-search-1 19.9 ms (1.6×), regex-capture-1 45.6 ms (1.01×), against rustc 1.100.1 on the same core.
- **sqrt** (first run). Six Newton steps in software; now `fsqrt`/`sqrtsd`/`fsqrt.d`.
