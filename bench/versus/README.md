# Sigma against C and Rust

    python3 bench/versus/run.py [speed] [build] [--rounds N] [--core C]

Each half takes a little over a minute. Programs run in turns, one at a time,
on one big core; builds use all cores. Every program's answer is compared
with the others'.

| files | task |
|---|---|
| `csv.*` | read an 88 MB file of 2,000,000 records, take all six fields apart (quotes included), add up by region |
| `sort.*` | sort 1,000,000 random 64-bit integers |
| `unpack.*` | gzip and zstd files of 12 MB unpacked, from memory to memory, or read and handed out 4 KB at a time |
| `project.py` | a generated program for build times: 40 modules of 12 functions, the same in each language |

"Same parser" and "same quicksort" are one algorithm written three times.
"Library" is what each language's users would call.

## Results

2026-12-25, arm64 (Cortex-A78 and A55, 4 each), gcc 14.2 and clang 19 at -O2,
rustc 1.100.1 `--release`, sigc -O2 with its run-time checks on. Median of 5
runs in ms; builds, of 3. The ratio is to the first column with a time.

| | C gcc | C clang | Rust | Sigma | Sigma's ratio |
|---|---:|---:|---:|---:|---:|
| CSV, same parser | 384 | 377 | 353 | 532 | 1.38× |
| sort, same quicksort | 118 | 118 | 117 | 128 | 1.08× |
| CSV, library | – | – | 430 (csv) | 385 | 0.90× |
| sort, library | 202 (qsort) | – | 34 (sort_unstable) | 45 | 0.23× |

| unpacking | C (zlib, libzstd) | Rust (flate2, ruzstd) | Sigma std | Sigma's ratio |
|---|---:|---:|---:|---:|
| gzip records, whole | 59 | 80 | 46 | 0.77× |
| gzip source, whole | 57 | 70 | 45 | 0.80× |
| gzip binary, whole | 62 | 71 | 55 | 0.89× |
| gzip records, 4 KB | 74 | 79 | 63 | 0.85× |
| gzip source, 4 KB | 69 | 69 | 59 | 0.85× |
| gzip binary, 4 KB | 74 | 70 | 70 | 0.95× |
| zstd records, whole | 35 | 133 | 38 | 1.08× |
| zstd source, whole | 27 | 104 | 28 | 1.03× |
| zstd binary, whole | 25 | 101 | 27 | 1.09× |
| zstd records, 4 KB | 41 | 122 | none | – |
| zstd source, 4 KB | 32 | 97 | none | – |
| zstd binary, 4 KB | 29 | 95 | none | – |

| build | C gcc | C clang | Rust | Sigma | Sigma's ratio |
|---|---:|---:|---:|---:|---:|
| optimized, clean | 2561 | 2724 | 3135 | 1017 | 0.40× |
| optimized, one constant edited | 358 | 381 | 2961 | 518 | 1.45× |
| debug, clean | 840 | 963 | 1847 | 535 | 0.64× |
| debug, one constant edited | 155 | 193 | 651 | 93 | 0.60× |

## Reading them

- **gzip**: std::comp::inflate, the same day. Before it std read Huffman codes
  one bit at a time and its 4 KB form worked CRC-32 out bit by bit: 362-504 ms
  whole and 1223-1337 ms by 4 KB, 6 to 17 times zlib's time.
- **CSV with std** goes a record at a time (csv::records), as Rust's csv does.
  csv::parse, which builds a tree of all fields, took 3212 ms and 1009 MB. Here
  the text is loaded first, in all languages; read through a window
  (csv::records_from) the file takes under 1 MB.
- **Sorting**: std::core::sort, also new that day, is of the kind Rust's is
  (branchless partition, small merges) and takes 1.3 times as long.
- **zstd**: std cannot unpack a stream.
- zstd's times vary by some 10% from run to run; differences below that in
  its rows mean nothing. The same quicksort's 1.08–1.11× held in every run.
- ruzstd is Rust's own zstd. The more usual `zstd` crate wraps libzstd, so its
  time is C's.
- "Clean" leaves std built, as libc and Rust's std are. cargo does not build
  releases incrementally unless told to. The generated program is small
  functions with loops, on which gcc spends time that sigil does not; other
  programs will give other ratios.
- arm64 only; one machine.
