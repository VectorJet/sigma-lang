# Changelog

## 0.2.0 (2026-12-28)

### Changes that can break your code

- `x as T` stops with R013 whenever an integer does not fit, sign changes and
  types above 64 bits included. Write `as[truncate, T]` where you want the bits.
- A decimal literal of 2^63 or more no longer becomes a negative `i64`: it is
  an error (S005). Hexadecimal, octal and binary literals are still bit patterns.
- Calling an op that takes `self: inout` ends every view borrowed from that
  store (S018), and a store passed by value cannot be lent `inout` (S019). Mark
  an op that changes its store `inout`.
- `effect[io]` is an exact bound now. A function that also writes a global
  needs `effect[io, state]`.
- `sigcc` reports `alias`, `weakref`, `ifunc` and `cleanup` attributes as errors.
  It used to skip them.

### Language

- Effects are inferred over the call graph, and `effect[...]` on a function is
  checked against what it does. `use[m with ...]` limits what a module may do.
- An effect can declare operations, handled across calls by
  `handle { } with { }`, with no heap and no stack switch.
- Modules may export the same name without clashing, `syntax` imports follow
  `export use`, and an enum works in `T | null`.
- `return[T from p]` can name a store passed by value.

### Standard library

- `std::comp` packs and unpacks zstd, brotli, xz, lzma, bzip2 and snappy, and
  its gzip and zlib are faster. HTTP bodies in zstd and brotli are decoded.
- New `std::core::sort`: `sort`, `sort_by`, `sort_stable_by` and `vector_sort`.
- `std::encoding::csv` reads one record at a time with `records` and
  `records_from`: 2,000,000 records in 385 ms, down from 3212 ms on the test
  machine.
- `std::text::regex` matches in linear time.
- Processes can append to files and report the status of their children;
  hash maps have `reserve[n]`.

### Speed

- All twelve ports in `bench/rust-runtime` run within 1.08x of the Rust
  originals on the machine they were measured on.
- Sigma runs level with clang -O3 on average over nbody, binary-trees,
  mandelbrot, fannkuch and spectral-norm on one arm64 phone. It took 1.27x
  clang's time before.
- sigil unrolls small counted loops over local arrays, keeps pairs of `f64`
  values in one vector register, and picks what to spill by its next use.
- C code built with `sigcc` gets fused multiply-add, 64-bit array indexes,
  better inlining and fewer copies.
- `malloc` and `free` no longer set up a large frame on every call.

### Tools

- `SIGMA.toml` takes `[checks]`, `[comptime]`, `[profile.MODE]` and more
  `[build]` and `[zork]` keys, and warns about a key it does not know (D055).
- `sig explain CODE --about FILE:LINE` explains one report. `-Z zork-prose`
  prints reports as paragraphs, and `test -v` and `build -v` end with a summary.
- `sigcc` honours `volatile`, `constructor`, `section`, `weak`, `aligned` and
  `noinline`, and passes vectors and unions as the C ABIs do.
- The reference is rewritten: a course, a page for each major concept and pages
  for the standard library. The playground takes standard input.

### Fixed

- A constant whose value names another constant, calls a function or uses
  `sizeof` can size an array in a store. It was refused with P031.
- `sizeof` of a store or enum declared further down is its real size when it
  sizes an array in a store. It was 0 for a store, with no error.
- `sizeof` of a store that holds an enum declared after it is its real size. It
  was too small.
- `u64 as i32`, `i16` and `i8` keep the values that fit. They always trapped.
- Integer literals above 64 bits, and integers given to a float, are exact.
- A 32-bit phi could take the place of a 64-bit one with the same constants.
- Text pushed into the document it came from is copied safely.
- Lazy counts in a regex (`x{1,3}?`) try alternatives in the right order.
- sigil no longer stops with E035 on some large rv64 programs, sig among them.
- Programs using `gba::audio` are no longer silent.

### Known problems

- `sizeof` of a store holding an enum with inferred width and a value above 255
  is too small. Give the enum a backing type.

## 0.1.0 (2026-12-13)

The first public release.
