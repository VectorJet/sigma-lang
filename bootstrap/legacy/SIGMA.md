# Σigma (Sigma) Programming Language

> **Version:** 0.2 — Bootstrap Phase
> **Implementation:** x86-64 assembly (NASM) for `sigc`, C (Zork error reporter), Sigma itself for `sigilc`
> **Target:** x86-64 Linux (ELF64) / AArch64 Linux (in progress)

---

## Table of Contents

1. [Why Assembly? A Homage to the Bootstrap Era](#1-why-assembly-a-homage-to-the-bootstrap-era)
2. [Philosophy & Design Goals](#2-philosophy--design-goals)
3. [Getting Started](#3-getting-started)
4. [Lexical Structure](#4-lexical-structure)
5. [Types](#5-types)
6. [Declarations & Definitions](#6-declarations--definitions)
7. [Statements](#7-statements)
8. [Expressions](#8-expressions)
9. [Control Flow](#9-control-flow)
10. [Memory Model & Pointers](#10-memory-model--pointers)
11. [Stores & Store Instances](#11-stores--store-instances)
12. [Functions](#12-functions)
13. [Operators (Ops)](#13-operators-ops)
14. [Built-in I/O & Variadic Calls](#14-built-in-io--variadic-calls)
15. [Standard Library](#15-standard-library)
16. [Features & Capabilities](#16-features--capabilities)
17. [Module System & Namespaces](#17-module-system--namespaces)
18. [Predicates & Base Clauses](#18-predicates--base-clauses)
19. [Assembly Embedding](#19-assembly-embedding)
20. [Semantic Analysis](#20-semantic-analysis)
21. [Compiler Architecture](#21-compiler-architecture)
22. [The Zork Error Protocol](#22-the-zork-error-protocol)
23. [sigilc — The sigIL Compiler in Sigma](#23-sigilc--the-sigil-compiler-in-sigma)
24. [Build System & Test Framework](#24-build-system--test-framework)
25. [Sample Programs](#25-sample-programs)
26. [Error Reference](#26-error-reference)
27. [sigIL — Sigma Intermediate Language](#27-sigil--sigma-intermediate-language)
28. [Future Directions](#28-future-directions)
29. [References & Influences](#29-references--influences)

---

## 1. Why Assembly? A Homage to the Bootstrap Era

If you're reading this and thinking "why in God's name would anyone write a compiler in x86-64 assembly in the year 2026?" — you're not wrong. It's an objectively ridiculous amount of effort. But there's a reason.

### 1.1 The Tape That Was Overwritten

In the early 1970s, Ken Thompson wrote the first B compiler — the direct ancestor of C — for the PDP-11. He wrote it in assembly because that was the only option. There was no C yet, no portable compiler, no bootstrap chain. You sat down, you wrote `mov`, `jmp`, and `syscall`, you punched it onto a paper tape or magnetic reel, and that was your compiler.

And then someone needed that tape for something else. The original B compiler source was **overwritten**. Lost. Gone. The bootstrap had to be redone from scratch.

This story has become a semi-mythologized piece of Unix lore, but its essence is true: in the early days of Bell Labs, magnetic tape was expensive and finite, and source code was a disposable intermediate artifact. You kept the binary, threw away the source, and moved on.

### 1.2 The Bootstrap Tradition

Dennis Ritchie's first C compiler started as an extension of B (called "NB" — New B), written in B itself. Once the compiler could parse enough C to compile its own source, the bootstrap was complete. The compiler was rewritten in C, and the dependency on B was severed forever. This self-hosting cycle — **write in assembly, bootstrap to your language, then throw away the assembly** — is the oldest tradition in systems programming.

Sigma follows that exact tradition. The pre-bootstrap `sigc` compiler is written in pure x86-64 assembly (NASM syntax), with a C-based error reporter (Zork) for the parts where C is genuinely more practical. Once Sigma is mature enough, the compiler will be rewritten *in Sigma itself*, and the assembly sources will become historical artifacts — a time capsule of how the sausage was made.

### 1.3 Why Not Rust? Why Not Zig? Why Not Literally Anything Else?

Because the point isn't to have a compiler — it's to have a compiler that was built from nothing, the way they did it in the 70s. The assembly source is the **seed crystal**. Everything else grows from it.

Writing the compiler in assembly means:
- **Zero dependencies** — The compiler has no runtime, no libc, no LLVM, no bootstrap chain.
- **Complete understanding** — Every byte of the compiler is accounted for. There's no magic.
- **The bootstrap is honest** — Sigma doesn't rely on any existing language infrastructure. It built itself.

This is, admittedly, kind of insane. But so was writing a multitasking operating system on a PDP-7 with 8K words of memory. Sometimes the insane approach is the only one that teaches you anything.

### 1.4 The Bootstrap Path

Sigma's self-hosting bootstrap proceeds in four distinct phases:

```
┌─────────────────────────────────────────────────────────────────────┐
│ Phase 1: Write sigIL in Sigma                                      │
│ ───────────────────────────────────────────────────────────────────│
│ Implement a Sigma-to-sigIL frontend in Sigma itself. This phase    │
│ produces a compiler that reads .sig source and emits sigIL IR,     │
│ validated by compiling existing test programs to sigIL text and    │
│ checking the output against the sigIL spec.                        │
│ Output: sigc-front → .sig ➜ .sigil                                 │
└─────────────────────────────────────────────────────────────────────┘
        │
        ▼
┌─────────────────────────────────────────────────────────────────────┐
│ Phase 2: Write assembly codegen backends (multiplatform)           │
│ ───────────────────────────────────────────────────────────────────│
│ Write sigIL-to-assembly backends for each target architecture:     │
│   - x86-64 (NASM) — primary target, runs today                     │
│   - ARM64 (aarch64) — for Apple Silicon / Raspberry Pi             │
│   - RISC-V (rv64gc) — for the open-hardware future                 │
│ Each backend reads sigIL text and emits target-specific assembly.  │
│ Output: sigc-backend-{arch} → .sigil ➜ .s                          │
└─────────────────────────────────────────────────────────────────────┘
        │
        ▼
┌─────────────────────────────────────────────────────────────────────┐
│ Phase 3: Write Sigma language frontend in Sigma                    │
│ ───────────────────────────────────────────────────────────────────│
│ Port the entire compiler frontend (lexer → parser → semantic       │
│ analysis → sigIL codegen) from assembly to Sigma itself. The       │
│ frontend is written as a Sigma program that reads .sig files and   │
│ writes .sigil files.                                               │
│                                                                    │
│ This is the big rewrite — replacing ~25,700 lines of NASM with     │
│ a fraction of that in Sigma, leveraging stores, typed functions,   │
│ predicate chains, and the standard library.                        │
│ Output: sigma-compiler.sig → .sig ➜ .sigil                         │
└─────────────────────────────────────────────────────────────────────┘
        │
        ▼
┌─────────────────────────────────────────────────────────────────────┐
│ Phase 4: Bootstrap                                                 │
│ ───────────────────────────────────────────────────────────────────│
│ 1. Compile sigma-compiler.sig with the old assembly sigc           │
│    (produces a sigil IR file, then back to assembly via backend)   │
│ 2. The resulting binary is a new compiler written in Sigma         │
│ 3. Compile sigma-compiler.sig with this new compiler               │
│ 4. If the output matches step 2, the bootstrap is complete         │
│ 5. The assembly sigc becomes a historical artifact                 │
│                                                                    │
│ At this point, Sigma is fully self-hosting — the compiler is       │
│ written in the language it compiles. The bootstrap is done.        │
└─────────────────────────────────────────────────────────────────────┘
```

### 1.5 Current Progress

The bootstrap is underway. The first compiler written in Sigma now exists:

- **`sigilc`** — a sigIL compiler written entirely in Sigma (`bootstrap/sigil/*.sig`),
  compiled by the assembly `sigc`. Its pipeline is `Parser.parse_file`
  (lexer + parser) → `Semantic.check` (SSA verifier) → `Arm64Emit.emit_all`
  (AArch64 assembly to stdout). See [§ 23](#23-sigilc--the-sigil-compiler-in-sigma).
- **Phase 1 (frontend)**, implemented in a modified order: the compiler reads
  **sigIL text** directly (`.sigil` → assembly) rather than `.sig` source to
  sigIL IR. The Sigma-to-sigIL frontend remains future work.
- **Phase 2 (backends)**, in progress: the **AArch64 backend** is the active
  target. Straight-line integer lowering, control flow, calls, phi
  parallel-copy emission, linear-scan register allocation, and
  load/store/alloca lowering are done. The **x86-64 backend** has not been
  started; `sigc` still generates x86-64 directly.
- **`sigc` itself is now written in Sigma.** The five compiler modules
  (`sigc/{lexer,main,semantic,parser,codegen}.sig`) are real Sigma in the
  seed dialect. They replace the hand-written NASM, which stays frozen in
  `seed/` as stage0. The C helpers (`toml.c`, `test_mode.c`,
  `zork_error_handlers.c`) stay C.
  - `build.sh` builds in stages: the seed builds stage1, and stage1 rebuilds
    itself as stage2. The build requires stage1 and stage2 to emit
    identical `.s`. Stage2 rebuilding itself (stage3) also gives an
    identical binary, apart from debug-info paths.
  - Each module keeps a small `@asm` ABI shim. It holds the syscall
    primitive, the process entry point (`_start`), raw-named shared tables
    and accessors that return their addresses, none of which the seed
    dialect can express. The modules call each other's Sigma functions
    directly.
  - `tools/bootstrap_gate.py` checks the Sigma `sigc` against the seed. Its
    `.s`, stdout, stderr and exit code are byte-identical on all 602 corpus
    files (tests, programs, and the compiler's own modules). The test suite
    passes, and the corpus compiles in about the same time as with the
    assembly compiler (within 10%).

---

## 2. Philosophy & Design Goals

Sigma is a general-purpose programming language focused towards mathematical
and scientific computing, designed with the following principles:

- **Empower the programmer**: Provide high-level abstractions (stores, typed functions,
  closures, predicates, limit loops) while preserving the ability to drop to raw assembly at
  any point via `@asm`.
- **Mathematical and scientific computing first-class**: Arbitrary-width integers,
  `float`, `complex`, `vec`, `matrix`, `tensor` types with syntax designed for
  mathematical readability, plus the bc engine for exact compile-time arithmetic.
- **Unbounded exact integers, no width ceiling**: `u[N]` / `i[N]` name any width, and the
  embedded bc engine (a GNU bc port) computes exact compile-time arithmetic for any
  magnitude. Unlike schemes capped at a maximum primitive width (e.g. Zig's 65,535-bit
  limit), Sigma has no such ceiling — `u65536` is a first-class valid type — while a
  native narrow fast path keeps the common case as efficient as any fixed-width language.
- **Deterministic performance**: No hidden allocations, no garbage collector, no runtime
  overhead beyond what you explicitly write. Variable storage is pre-allocated in BSS
  or on the stack.
- **Safety without a runtime**: The semantic pass enforces type checking, mutability
  constraints, bounds checking (via `vec[size]`), and pointer escape analysis —
  all at compile time.
- **No standard library dependency**: The compiler and generated binaries make direct
  Linux syscalls. There is no libc dependency. The "standard library" is a set of
  `.sig` files shipped with the compiler.
- **Self-hosting path**: The compiler is written in assembly today but the plan is to
  eventually bootstrap Sigma through itself.

---

## 3. Getting Started

### 3.1 Installation & Building

```bash
git clone <repo>
cd sigma
./build.sh          # builds the sigc compiler
```

Requirements:
- NASM (Netwide Assembler) for assembling the compiler and generated code
- x86-64 Linux cross-linker (`x86_64-linux-gnu-ld`)
- x86-64 Linux GCC for compiling the Zork C helpers
- qemu-x86_64 (for running compiled output on non-x86 hosts)

### 3.2 Compiling a Sigma Program

```bash
./build/sigc my_program.sig    # produces build/output.s
nasm -f elf64 build/output.s -o build/output.o
x86_64-linux-gnu-ld build/output.o -o build/my_program
qemu-x86_64 ./build/my_program
```

The output assembly path defaults to `build/output.s`; the optional `-o <file>`
flag overrides it (`sigc my_program.sig -o out.s`). The test harnesses use this
so the main and sigIL suites can run concurrently without clobbering each
other's assembly output.

#### 3.2.1 Batch compile: `sigc test`

`sigc` is a single-threaded, single-file pipeline, so batch parallelism is
process-level: the `test` subcommand scans a directory for `test_*.sig` files,
forks up to `N` workers, and each worker re-execs `sigc` on one file with its
stderr captured through a pipe. Results are printed in file order and the exit
code is the number of files that failed.

```bash
./build/sigc test                    # compiles every tests/test_*.sig (default dir: tests/)
./build/sigc test tests/ -j 8        # 8 parallel workers (default: CPU count)
./build/sigc test -j 2 --keep        # keep assembly in build/test_out_<n>.s
./build/sigc test a.sig b.sig        # explicit file list instead of a directory
```

The driver captures each worker's diagnostics and prints a per-file `✓ passed` /
`✗ failed (exit N)` report plus a `N files, M passed, K failed[, Z skipped]`
summary. Because workers are independent processes, a crashing file can never
take the pool down.

#### 3.2.1.1 Grading context: `//` annotations

Each test file states its own grades in comment lines near the top — the same
grading context the python harness (`run_all_tests.py`) encodes in its maps —
so `sigc test tests/` reports a clean pass over the real suite (expected-failure
tests count as passed, output-carrying tests are compiled/assembled/linked/run
and compared):

```
// skip                                 not compiled or run at all
// expect-error: 1 error[C023]          must fail to compile (counts as passed)
// expect-out-raw: 42\n                 full pipeline: compile → nasm → ld → run
// stdin: Hello from stdin!\n           stdin payload for the run step
// expect-halt                          run must exit non-zero on purpose
```

* A key matches after the `//` and one blank; its value is the rest of the line.
  Repeatable keys (`stdin:`, `expect-out-raw:`) append their decoded bytes
  verbatim — no implied newline — so a payload is reconstructed byte-exact.
* Escapes: `\n` `\t` `\r` `\\` `\"` and `\uXXXX` (one raw byte each), so NUL
  bytes in an expected stream are spelled `\u0000`.
* `expect-error:` takes the expected process code followed by the substring the
  compiler's stderr must contain (case-insensitive, like the harness). Lines
  with no annotation grade as plain compile-only tests, exactly like a test
  file without grading context.
* `expect-out-raw:` entries run the full pipeline (compile, assemble with nasm,
  link with ld, execute) and compare stdout byte-for-byte; the run step closes
  inherited file descriptors so tests see a fresh fd table, and a 30-second
  alarm bounds runaway programs. Only the first 8 KiB of a file are scanned
  for annotations — the top comment block is the right home for them.
* Precedence: `skip` beats `expect-error` beats `expect-out-raw` (mirrors the
  harness: `SKIP_FILES`, then `EXPECTED_FAILURES`, then `EXPECTED_OUTPUTS`).

#### 3.2.2 Multithreading

The compiler proper is hand-written single-pass x86-64 assembly with global
state throughout (source buffer, lexer positions, the AST arena, node
attribution, epoch maps), so *in-process* threading would be a rewrite for no
real gain — a single file compiles in milliseconds. Parallelism that matters is
across files, which this project does at the process level: `run_all_tests.py`
runs the sigma suite concurrently on a thread pool, and `sigc test` (above)
brings the same model into the compiler itself.

Or use the test runner which automates the full pipeline:

```bash
python3 run_all_tests.py            # auto-detects native exec (no qemu prefix)
python3 run_all_tests.py --qemu     # force qemu-x86_64
python3 run_all_tests.py --native   # force direct exec
```

The runner probes whether a bare exec of `build/sigc` works (native x86-64
hosts, or emulated userspaces where direct exec succeeds) and skips the
`qemu-x86_64` prefix when it does — one less emulation layer, and it fixes the
FFI fixtures, whose dynamically-linked binaries link the cross-sysroot
interpreter in natively. `--qemu`/`--native` force either mode.

### 3.3 Hello World

```sigma
use[std.io];

declare func[main] {
    op io.out[str]["Hello, world!\n"];
}
```

### 3.4 Building the sigIL Compiler (sigilc)

The sigIL compiler is written in Sigma and is itself a set of modules: each
core (`bootstrap/sigil/*.sig`, `bootstrap/sigil/arm64/*.sig`) is a reusable
store that declares its own `use[]` imports, and `bootstrap/sigil/main.sig`
imports all of them (`use[lexer]`, `use[parser]`, `use[semantic]`,
`use[arm64.all]`, …). Cross-module constant reads are qualified
(`lexer.TT_ADD`, `all.R0`); store ops keep global labels. The compiler is
built by compiling the entrypoint directly with `sigc` — there is no
concatenation step:

```bash
make                    # builds build/sigilc (compiles bootstrap/sigil/main.sig)
make test-arm64         # end-to-end AArch64 fixtures under qemu-aarch64
make test               # full sigIL suite (run_all_tests.py --sigIL)
```

Usage:

```bash
./build/sigilc program.sigil > program.s       # sigIL -> AArch64 assembly
aarch64-linux-gnu-as -o program.o program.s
aarch64-linux-gnu-ld -o program program.o
qemu-aarch64 ./program
```

#### 3.4.1 Benchmark: sigIL suite vs. Sigma suite

Timings measured on the development machine (qemu-x86_64, release build,
August 2026), running each suite end-to-end from the repository root:

| Suite                | Command                                  | Result        | Time  |
|----------------------|------------------------------------------|---------------|-------|
| Sigma (full suite)   | `python3 run_all_tests.py`               | 533 passed    | ~12s  |
| sigIL (full suite)   | `python3 run_all_tests.py --sigIL`       | 50 passed     | ~2.2s |

The sigma suite now runs its 552 tests **concurrently** (thread pool sized to
`os.cpu_count()`; each worker uses unique `build/sig_out_<n>.*` artifacts and
module deps are pre-staged single-threaded, so shared paths are never written
during the run). On 8 cores that is ~46s → ~12s; on bigger machines it scales
with the core count.

Notes:

- The sigIL suite wall time was previously ~120s because the harness rebuilt
  the whole sigilc binary (sigc → nasm → ld) once **per ARM64 fixture**.
  Later harness fixes cut it to ~4s (faster than the Sigma suite by ~14×):
  the lexer, parser, semantic, and arg-types driver binaries are compiled
  **once** and run against every fixture via an argv-passed path (instead
  of recompiling the ~3,000-line core stack per test, which was ~6s × 6 for
  the semantic tests alone), `build/sigilc` is rebuilt only when stale, and
  — the big one — every driver binary is now rebuilt **only when stale**
  (ELF-magic + mtime check against the driver source, the cores it imports,
  and the harness itself). nasm used to take ~10-20s on sigc's unoptimized
  output for the core-embedding drivers, so rebuilding them on every run was
  ~34s of the old ~38s suite; sigc's codegen now emits global vec storage as
  zero-initialized `.bss` (`resb`) instead of 11.6MB of `times N db 0` blobs
  in `.data` (lengths filled by a tiny `_start` table loop), and all
  assembler invocations use `nasm -O1` — the default `-O0` level does
  pathological multi-pass relaxation on the ~2,000 forward branch
  references sigc emits per driver (nasm was ~10× slower per line than
  plain movs), while `-O1` avoids it (3.3s → 0.4s on the sigilc driver).
  Codegen also emits counter-unique control-flow labels as **global** (not
  NASM local) and the bounds/null/neg-len fail blocks once as shared
  globals instead of once per function, shrinking the driver ~45K → ~36K
  lines, and drops the dead `dq <len>` fat-pointer slot that preceded each
  string literal (lengths come from `_len equ` constants / `io_strlen`,
  never from memory) and moves zero-valued consts to `.bss` `resq 1`.
  Together: the rebuild-from-scratch path is now ~20s → ~4.5s (all five
  drivers + tests), steady-state sigIL runs ~2s, and the old/new sigilc
  binaries produce byte-identical output on every fixture. The 12 ARM64
  end-to-end fixtures additionally run concurrently (each with its own
  artifact names, results printed in fixture order), cutting that section
  from ~2.5s to ~0.7s.
- The per-compile comparison is the meaningful one. On matched ~55KB inputs
  (both compilers comfortably within their limits — sigc caps at a 64KB
  lexer buffer; sigilc's fixed arenas now cover ~500KB+ inputs: 65,536 AST
  nodes, a 512KiB string table with 32-bit name offsets, and 65,536-slot
  hash tables), measured under the same qemu-x86_64 binfmt interception:

  | Compiler | Input        | Time     | ms/KB |
  |----------|--------------|----------|-------|
  | sigc     | 53KB .sig    | ~670 ms  | 12.6  |
  | sigilc   | 57KB .sigil  | ~235 ms  | 4.1   |

  sigilc is therefore **~2.9× faster per KB than sigc**, comfortably past
  the 2× target. Rationale: sigIL is an intermediate representation — its
  compiler must be fast enough that when the Sigma compiler itself is
  bootstrapped through sigIL, the resulting compiler is at least as fast
  as the hand-written one.

  The same matched inputs give the full build-to-run (compile → assemble →
  link → execute) comparison. Both produce a correct result (sigc prints
  400; sigilc exits with 400, truncated to 144 by the 8-bit exit code):

  | Pipeline        | Compile | Assemble | Link | Run | Total |
  |-----------------|---------|----------|------|-----|-------|
  | sigc → nasm → x86-64 | ~670 ms | ~170 ms | ~6 ms | ~14 ms | **~870 ms** |
  | sigilc → as → AArch64 | ~230 ms | ~40 ms | ~6 ms | ~10 ms | **~290 ms** |

  And the from-scratch bootstrap builds (after a `make clean`-style wipe):

  | Build                               | Time  |
  |-------------------------------------|-------|
  | sigc from `sigma/*.s` (build.sh)    | ~1.2s |
  | sigilc from `bootstrap/sigil/*.sig` | ~0.8s |
  | AArch64 binary (sigilc→as→ld)       | ~0.1s |
- The optimization history (all byte-identical output, full suites green):
  1. **O(n²) → O(1) temp resolution.** QBE resolves `%temp` names to numeric
     IDs at parse time via a hash table; the port did linear name scans in
     `find_temp`/`temp_defined_before`/`note_use` (semantic + isel/emit).
     `build_temp_index` now rebuilds a per-function open-addressing name→ID
     table once per pass (O(fn)), and `instr_block`/`instruction_precedes`
     became O(1) via parse-time `node_block`/`node_order` maps. This alone
     took the 48KB benchmark from ~6.0s to ~0.96s.
  2. **Buffered stdout.** `io.out` issues one write(2) syscall per string;
     the emitter made ~65K syscalls per compile (96% of runtime under
     qemu). `Arm64Emit` now accumulates output in an 8KB buffer flushed in
     chunks — 18 syscalls total.
  3. **O(n²) → O(n) register allocation.** The linear-scan assignment in
     `isel.prepare` re-scanned every prior interval per temp; it now tracks
     a per-register busy-until position (QBE rega style), cutting the
     5-function benchmark from ~715ms to ~205ms.
  4. **Verifier linear scans → O(1) hash lookups.** `find_type`/
     `find_function`/`label_exists`/`find_block`/`last_instruction` and the
     duplicate-global/param/block-label checks now use the parser's decl,
     block-label, and temp indexes instead of walking the node pool.
  5. **Raised fixed arenas + 32-bit name offsets.** Node pool 16K→65,536
     nodes, hash tables 16K→65,536 slots, string table 128KiB→512KiB — and
     the AST name field widened from a 16-bit word to a 32-bit dword. The
     16-bit field silently truncated string-table offsets past 64KiB,
     aliasing unrelated names (E005/E014/E004 garbage on any input whose
     names exceeded 64KiB of string table, e.g. a 189KB benchmark: the old
     build died with a bounds check at 16K nodes, the new one compiles it
     to correct AArch64 in ~0.6s and the binary exits with the right code).
  6. **Global vecs move from `.data` to `.bss` (sigc codegen).** The raised
     arenas bloated sigc's output: every global `vec[]` was emitted as
     `dq <len>` + `times N db 0` in `.data`, so the sigilc driver carried
     ~11.6MB of zero blobs and nasm took ~14-22s per core-embedding driver
     (superlinearly slow on the blob bytes). sigc now emits
     `[resq 1 length slot][var_<name>: resb N]` in `.bss` (zero file bytes)
     and a contiguous `vec_len_init_table` of `dq var_<name> - 8, <count>`
     rows; `_start` fills every length slot before calling `main`, mirroring
     the runtime length init local vecs get in their prologues. The length
     slot is deliberately unlabeled (`var_<name> - 8` addressing) so a real
     variable named `<name>_len` can never collide with it. The rebuild
     path dropped ~40s → ~20s, driver object sizes ~11.6MB → ~0.5MB, and
     the change is invisible to generated code (same layout, same
     label-8 accessor convention).
  7. **nasm `-O1` + codegen label/template cleanup (sigc).** The remaining
     ~6s of nasm per driver was not instruction forms but `-O0`'s
     multi-pass relaxation: sigc emits ~2,000 forward branch references
     per driver, and `-O0` resolves them with a superlinear pass count
     (~10× slower per line than plain movs). `-O1` avoids it entirely
     (3.3s → 0.4s on the sigilc driver, byte-identical output). Along the
     way codegen switched counter-unique control-flow labels to global
     NASM labels (`.L_*` → `L_*`) and emits the bounds/null/neg-len fail
     blocks once as shared globals instead of once per function (they were
     duplicated 158×), shrinking the driver ~45K → ~36K lines. Every nasm
     invocation — the Makefile, the harness, and now `build.sh`'s sigc
     sources — passes `-O1` (sigc's own build drops ~1.1s → ~0.33s of
     nasm); the full rebuild-from-scratch path is now ~4.5s (all five
     drivers + the 50 sigIL tests), down from ~20s.
  8. **Dead string-literal slots and zero consts leave `.data` (sigc).**
     Each string literal previously emitted `align 8` + `dq <len>` before
     its bytes — a legacy fat-pointer slot that nothing ever reads
     (lengths are assembled as `_len equ` constants or computed by
     `io_strlen`; `[str_lit_N - 8]` never appears in generated code), so
     it was deleted (~8.7K lines / ~8KB of dead `.data` in the driver).
     Consts whose literal value is 0 (e.g. `const TT_EOF = 0`) now emit
     `.bss` `resq 1` instead of `.data` `dq 0`. Old vs new sigc binaries
     produce byte-identical runtime output on all fixtures; suites stay
     green (sigIL 50/0, full 533/0, `make test-arm64`).
  9. **Sigma test suite runs concurrently (harness).** The 552-test loop
     now runs through a thread pool sized to `os.cpu_count()` (8 → ~12s
     from ~46s; scales with cores). Each worker gets unique artifacts
     (`build/sig_out_<n>.s/.o/_run` via `sigc -o`) and the O_TRUNC-
     under-QEMU unlink workaround became unnecessary; module deps are
     pre-staged single-threaded because a worker truncating a shared
     `build/<mod>.sig` while another's compile read it produced a partial
     module (C027 garbage). Results still print in sorted order with the
     same format; `--sigIL` mode is unchanged.

  Two latent bugs surfaced and were fixed along the way: FNV-1a overflowed
  the 64-bit accumulator for names ≥ 4 chars (negative hash → negative slot
  index → bounds check), and `name_hash` clobbering the shared `result` var
  leaked the hash value out as a bogus temp ID for undefined names.


---

## 4. Lexical Structure

### 4.1 Comments

```sigma
// Line comment

/* Block comment */
```

### 4.2 Identifiers

Identifiers begin with a letter (alpha, Unicode Greek `φγτε`) or underscore, and
continue with alphanumeric characters or underscore. They are case-sensitive.

### 4.3 Keywords & Semantic Behaviors

Sigma features a strict, explicit set of keywords governed by fundamental execution and memory principles:

#### 4.3.1 The Blueprint vs. Immediate Execution Rule
`declare` explicitly introduces something into the program without executing or using it at that point.

General rule:
```
declare exists  -> definition exists, not executed yet
declare absent  -> immediate use/execution
```

`declare` is not a forward declaration. A forward declaration is a promise that something exists elsewhere. Sigma declarations contain the actual definition.

- **Invalid**: `declare func[foo];` (because there is no complete implementation).
- **Invalid**: `func[foo];` (if used as a definition without a valid execution context).
- The compiler validates declared entities immediately.

```sigma
declare func[foo] {
    ...
}
```
`foo` now exists in the symbol table and can be referenced later.

#### 4.3.2 Symbol Collisions
All declared entities occupy namespaces.

```sigma
declare func[foo] {
    ...
}

func[foo] {
    ...
}
```
Results in a **fatal compiler error**. The programmer must rename one of the symbols. No silent shadowing or replacement.

#### 4.3.3 Declaring Incomplete Entities
`declare` may be placed before any entity type: `declare func`, `declare op`, `declare variable`, `declare datatype`, `declare expression`, etc. The implementation must exist for the declaration to be valid. Mutable entities may either require initialization, allow omission, or receive a default value *(final behavior TBD)*.

#### 4.3.4 Execution Model & Styles
Sigma supports explicit execution models. The compiler must not infer execution order from style; execution must be explicitly defined.

##### Execution Hooks
Functions can attach execution points:
```sigma
func[setup] -> before[main] { ... }
declare func[main] { ... }
func[cleanup] -> after[main] { ... }
```
*Meaning*: `setup` executes before `main`, and `cleanup` executes after `main`. Equivalent syntax may use `@` (e.g. `@before[main]`).

##### Timeline Blocks
Execution order can be defined explicitly:
```sigma
declare timeline {
    eval setup[];
    eval main[];
    eval cleanup[];
}
```
The timeline is a visible execution graph. If mixed style requires a timeline, absence of one may be rejected.

##### Execution Style Modes & What Executes Where
A module can explicitly declare its execution style mode using `mode[...]`. If no explicit mode header is specified, **`mode[mixed];` is the default execution mode**:

1. **`mode[mixed];` (Default Mode)**:
   - **Module Init Phase**: Undeclared executable constructs (e.g. undeclared `func[...]` blocks, top-level `op` calls) are evaluated top-to-bottom during module initialization upon load before `main`.
   - **Deferred Symbol Resolution**: Declared constructs (`declare func`, `declare store`, `declare op`) introduce reusable symbols into the symbol table and **do not execute until referenced**.
   - **Program Entry Phase**: The reserved `main` entry point (`func[main] { ... }`) executes.
   - **Execution Hooks Phase**: Functions with `-> before[main]` or `@before` run before `main`; functions with `-> after[main]` or `@after` run after `main`.
   - **Timeline Phase**: `declare timeline { ... }` blocks explicitly orchestrate multi-phase execution steps (`eval setup[]; eval main[]; eval cleanup[];`).

2. **`mode[classic];` (Strictly C-Style)**:
   - **Program Entry Phase**: Execution begins strictly at `func[main] { ... }`.
   - **Sequential Control Flow**: Imperative top-to-bottom stack-frame-driven execution inside functions.
   - **Top-Level Restrictions**: Undeclared immediate code outside `main` is forbidden; top-level memory must live inside `declare store[...]` or `const`.

3. **`mode[functional];` (Strictly Functional)**:
   - **Graph Evaluation**: Execution is driven purely by evaluating target expressions (`eval`) via dependency graph resolution.
   - **Purity & Binding**: Code consists of immutable expression bindings (`expr`), pure functions (`func`), and pure boolean predicates (`pred`).
   - **Disallowed Mutations**: Top-level imperative side-effectful `op` mutations or arbitrary orderings outside the evaluation graph are disallowed.

##### `main`
`main` is a reserved keyword representing the program entry point (`func[main] { ... }`).

##### Multiple Execution Styles Interaction
1. Execution hooks (`func[setup] -> before[main]`)
2. Timeline (`declare timeline { eval setup[]; eval main[]; }`)
3. Mixed mode (`mode[mixed];`)

They may be used together. The compiler normalizes them into the same internal execution representation.
- **Deduplication**: Equivalent execution declarations are deduplicated (`func[setup] -> before[main]` + `declare timeline { eval setup[]; eval main[]; }` runs `setup` only once).
- **Explicit Duplication**: Explicit duplicate execution in a timeline (`eval setup[]; eval setup[];`) is preserved and runs `setup` twice.
- **Contradictions**: Conflicting execution declarations trigger compiler errors.

#### 4.3.5 Functional & Side-Effect Disambiguation
- **`func`**: Defines a typed function computing a return value. Practical by default (allows side effects). Purity is automatically detected and optimized by the compiler.
- **`op`**: Engine of side effects. Impure, returns `void`. Used for state mutations (`op set[...]`), hardware writes, or I/O (`op io.out[...]`).
- **`eval`**: Counterpart to `op`. Explicitly triggers pure function evaluation or mathematical computation returning a value.
- **`pred`**: Specialized, strictly pure boolean predicate. Cannot mutate memory, write to disk, or return non-bool types.
- **`expr`**: Binding capturing a value (`expr[y] = x + 1`). Inside a block it is an immutable local alias; at the top level it declares a mutable global scalar (`expr[g] = 63`, § 6.5). Not a callable block.

#### 4.3.6 State Container & Mutability Rules
- **`store`**: The primary memory container. Global scalars declared with top-level `expr[x] = v` also exist (§ 6.5).
- **`const`**: Compile-time immutable constant (`const[int][MAX] = 100`). Inlined or placed in `.data`.
- **`mut`**: Explicit gatekeeper for mutation. All fields are immutable by default; modifying a field via `op set` requires `mut`.
- **`var`**: Explicit untyped 64-bit qword memory slot inside a store layout.

#### 4.3.7 Control Flow & Symbolic Math
- **`limit`**: Bare-metal loop construct (`limit [init, condition, step]`). Iterator variable is loop-local and mutable during step execution.
- **`over` / `to`**: Bounds-checked iteration over memory collections or ranges (`over [i = 0 to 10]`).
- **`wrt`**: "With respect to" qualifier for symbolic calculus (`eval math.grad[f wrt x]`).
- **`base`**: Declarative recursion exit condition (`base [n -> 0] { return[1]; }`).
- **`match`**: Value dispatch against literal list, `[min..max]` range,
  or `if [cond]` guard patterns with a `[]` catch-all arm (`match[x] { ... };`).
- **`return`**: Safe function return handing back a value and unwinding the stack frame.
- **`halt`**: Violent immediate abort (`op halt[];`) compiling to `hlt` / exit syscall.

#### 4.3.8 Diagnostics & Zork Protocols
Warnings are for style issues, not invalid semantics (e.g. `warning[W010]: multiple execution declaration styles used in this module`). Zork provides contextual explanations after errors:
```
error[S009]: Cannot mutate an immutable binding

[Zork] Only 'mut' variables can be reassigned.
[Zork] Constants and function parameters are immutable by default.
```
Optional typo suggestions can be enabled via `sigma build --fuck` (e.g., `[Zork] Did you mean to write 'io.in'?`).

#### 4.3.9 Static Linking
- **Default Behavior**: Sigma builds **statically linked** executables (`ldd program` -> `not a dynamic executable`).
- **Dynamic Linking**: Opt-in via `sigma build --dynamic`. Static is default for zero-dependency standalone binaries.

| Keyword     | Token Constant    | Purpose                            |
|-------------|-------------------|------------------------------------|
| `declare`   | TT_DECLARE (10)   | Blueprint / deferred declaration   |
| `func`      | TT_FUNC (11)      | Function declaration               |
| `store`     | TT_STORE (12)     | Store (struct-like) declaration    |
| `expr`      | TT_EXPR (13)      | Immutable expression binding       |
| `op`        | TT_OP (14)        | Impure operator call or statement  |
| `eval`      | TT_EVAL (15)      | Pure evaluation statement          |
| `pred`      | TT_PRED (16)      | Pure boolean predicate             |
| `limit`     | TT_LIMIT (17)     | Bare-metal loop construct          |
| `base`      | TT_BASE (18)      | Recursion base case clause         |
| `use`       | TT_USE (19)       | Module import directive            |
| `const`     | TT_CONST (20)     | Compile-time constant              |
| `mut`       | TT_MUT (21)       | Mutable field modifier             |
| `var`       | TT_VAR (22)       | Untyped 64-bit field declaration   |
| `return`    | TT_RETURN (23)    | Function return statement          |
| `halt`      | TT_HALT (24)      | Immediate execution halt (`hlt`)   |
| `set`       | TT_SET (25)       | Mutation statement (`op set[x]=v`) |
| `of`        | TT_OF (26)        | Container element type             |
| `size`      | TT_SIZE (27)      | Array/tensor size dimension        |
| `over`      | TT_OVER (28)      | Collection iteration               |
| `wrt`       | TT_WRT (29)       | "With respect to" (calculus)       |
| `to`        | TT_TO (30)        | Range bound operator               |
| `as`        | TT_AS (31)        | Module / symbol alias              |
| `true`      | TT_TRUE (32)      | Boolean literal (`true`)           |
| `false`     | TT_FALSE (33)     | Boolean literal (`false`)          |
| `null`      | TT_NULL (34)      | Null pointer / reference literal   |
| `void`      | TT_VOID (35)      | Void return type keyword           |
| `sym`       | TT_SYM (36)       | Symbolic evaluation type           |
| `num`       | TT_NUM (37)       | Numeric supertype keyword          |
| `any`       | TT_ANY (38)       | Untyped memory escape hatch        |
| `bool`      | TT_BOOL_KW (39)   | Boolean type keyword               |
| `int`       | TT_INT_KW (40)    | Integer type keyword               |
| `float`     | TT_FLOAT_KW (41)  | Float type keyword                 |
| `str`       | TT_STR_KW (42)    | String type keyword                |
| `complex`   | TT_COMPLEX_KW (43)| Complex number type                |
| `vec`       | TT_VEC_KW (44)    | Vector type keyword                |
| `matrix`    | TT_MATRIX_KW (45) | Matrix type keyword                |
| `tensor`    | TT_TENSOR_KW (46) | Tensor type keyword                |
| `unknown`   | TT_UNKNOWN (47)   | Unknown type marker                |
| `infty`     | TT_INFTY (48)     | Infinity literal ($\infty$)        |
| `addr`      | TT_ADDR (90)      | Address-of operator                |
| `deref`     | TT_DEREF (91)     | Dereference operator               |
| `byte`      | TT_BYTE_KW (92)   | Byte type keyword                  |
| `break`     | TT_BREAK (93)     | Break out of limit loop            |
| `ptr`       | TT_PTR_KW (100)   | Pointer type keyword               |
| `if`        | TT_IF (94)        | Conditional arm                    |
| `elif`      | TT_ELIF (95)      | Else-if conditional arm            |
| `else`      | TT_ELSE (96)      | Else conditional arm               |
| `public`    | TT_PUBLIC (97)    | Store field visibility (`.` / `::` access) |
| `private`   | TT_PRIVATE (98)   | Store field visibility (default)   |
| `export`    | TT_EXPORT (99)    | First-class spelling of `public` (flattening re-exports) |
| `match`     | TT_MATCH (102)    | Value dispatch / pattern matching  |

### 4.4 Operators & Punctuation

Punctuation characters:

| Char(s)     | Token      | Name              |
|-------------|------------|-------------------|
| `[`         | LBRACKET   | Left bracket      |
| `]`         | RBRACKET   | Right bracket     |
| `{`         | LBRACE     | Left brace        |
| `}`         | RBRACE     | Right brace       |
| `(`         | LPAREN     | Left paren        |
| `)`         | RPAREN     | Right paren       |
| `;`         | SEMI       | Semicolon         |
| `.`         | DOT        | Dot               |
| `..`        | DOTDOT     | Range (`[min..max]` match pattern) |
| `,`         | COMMA      | Comma             |
| `→` or `->` | ARROW      | Arrow             |
| `@`         | AT         | At-sign           |
| `~`         | TILDE      | Bitwise NOT (prefix) |
| `<<`        | SHL        | Shift left        |
| `>>`        | SHR        | Arithmetic shift right |
| `::`        | DOUBLE_COLON | Deprecated alias of `.` (W004) — kept for bootstrap |

Binary operators (sorted by precedence, high to low):

| Precedence | Operators                     | Associativity | Description                          |
|------------|-------------------------------|---------------|--------------------------------------|
| 1 (highest)| `*`, `/`, `%`                 | Left          | Multiply, divide, mod                |
| 2          | `+`, `-`                      | Left          | Add, subtract                        |
| 3          | `<<`, `>>`                    | Left          | Bitwise shift left / arithmetic shift right |
| 4          | `<`, `>`, `<=`, `>=`, `==`, `!=` | None       | Comparison & equality                |
| 5          | `&`                           | Left          | Bitwise AND                          |
| 6          | `^`                           | Left          | Bitwise XOR                          |
| 7          | `\|`                          | Left          | Bitwise OR / union type              |
| 8          | `&&`                          | Left          | Logical AND                          |
| 9 (lowest) | `\|\|`                        | Left          | Logical OR                           |

Bitwise operators (`&`, `|`, `^`, `<<`, `>>`) operate on 64-bit signed
integers and produce an `int`; both operands must be `int` (or `any`), else
`error[S004]` is reported. `>>` is an *arithmetic* shift: it sign-extends
(`-8 >> 2` is `-2`). Shift counts are masked to 6 bits (mod 64). `~x` is the
one's complement (`~5` is `-6`). Constant expressions involving bitwise ops
fold at compile time (e.g. `vec[byte][buf] size[1 << 8]`).

Prefix unary operators: `!` (logical not), `-` (arithmetic negation),
`~` (bitwise NOT)

Update operators (used in limit loop init/step slots, `op set[x] += v`
mutation targets — including vec-element targets like `op set[lst[i]] += 1`
(§ 13.5) — and store-instance field initializers):
`=`, `+=`, `-=`, `&=`, `|=`, `^=`, `<<=`, `>>=`

### 4.5 Literals

```sigma
42                      // Integer literal
3.14                    // Float literal
"hello\n"               // String literal (with escape sequences)
't'                     // Single character (byte)
true                    // Boolean literal
false                   // Boolean literal
null                    // Null literal
infty                   // Infinity literal (∞)
```

String escape sequences:

| Escape  | Meaning           |
|---------|-------------------|
| `\n`    | Newline (0x0A)    |
| `\t`    | Tab (0x09)        |
| `\r`    | Carriage return   |
| `\0`    | Null character    |
| `\\`    | Backslash         |
| `\"`    | Double quote      |
| `\xNN`  | Hex byte value    |

### 4.6 Backtick Strings

For NASM-compatible raw string emission in `.data` sections, backtick-quoted
strings preserve escape sequences as NASM interprets them:

```sigma
@asm {
    db `Hello\nWorld`, 0
}
```

---

## 5. Types

### 5.1 Primitive Types

| Type      | Description               | Codegen Representation |
|-----------|---------------------------|-----------------------|
| `int`     | Signed 64-bit integer     | qword (8 bytes)       |
| `float`   | Double-precision float    | qword (8 bytes)       |
| `byte`    | Single byte               | byte (1 byte)         |
| `bool`    | Boolean (0 or 1)          | qword (8 bytes)       |
| `str`     | Null-terminated string ptr| qword (8 bytes, pointer) |
| `void`    | No value                  | N/A                   |
| `null`    | Null value                | qword (8 bytes, 0)    |
| `any`     | Unknown/dynamic type      | qword (8 bytes)       |
| `sym`     | Symbolic expression       | qword (8 bytes)       |
| `num`     | Numeric (int|float)       | qword (8 bytes)       |
| `complex` | Complex number            | 16 bytes (2 qwords)   |
| `unknown` | Unresolved type           | qword (8 bytes)       |
| `ptr`     | Generic pointer           | qword (8 bytes)       |

**Arbitrary-width integers.** The list above gives fixed convenience forms; the
integer family itself is `i[N]` / `u[N]` for any width N, with no ceiling. The
embedded bc engine (a port of GNU bc) performs exact compile-time arithmetic, and
the backend lowers widths beyond the native word to native limb arrays. `u65536`
is as valid as `u8`.

### 5.2 Compound Types

```sigma
vec[int][arr] size[100];             // Fixed-size array of 100 ints
vec[byte][buf] size[64];             // Byte buffer of 64 bytes
matrix[float][m] size[10][10];       // 10×10 float matrix (spec)
tensor[float][t] size[3][3][3];      // 3×3×3 tensor (spec)
```

### 5.3 Function Types

Functions are **type constructors**: `func[<param types...>] return[<ret type>]`
constructs a function type, exactly as `vec[inner]` constructs a vector type.
A value of a function type is a *function pointer* — produced by `addr[func]`
(§ 8.6) and called indirectly via `fp[args]` or `eval fp[args]` (§ 12.6):

```sigma
func[int, int] return[int]      // takes (int, int), returns int
func[] return[void]             // takes nothing, returns nothing
func[str] return[ptr]           // takes a str, returns a ptr
```

Function types compose with every other type position — typed `expr` binds
(`expr[func[..] return[..]][fp]`), union branches (`func[..] | null`),
function parameters (`f[func[..] return[..]]`), and consts. `ptr` is an
opaque pointer type, *not* a type constructor: `ptr[func[..]]` is rejected
with a hint pointing at `func[args...] return[type]`.

### 5.4 Union Types

Types can be combined with `|` to form union types. This is used primarily for
nullable values and tagged variants:

```sigma
int | null         // Nullable integer
str | int          // String or integer
```

Union types are represented in the type graph as `KIND_UNION` nodes with
left and right branch type pointers. The semantic checker uses union
compatibility rules: a value matches a union if it matches any branch.

### 5.5 Type Expressions

Type expressions are parsed from identifier/keyword tokens and can include
subtype qualifiers, type-constructor arguments, and union composition:

```sigma
int                 // Simple type
float.real          // Subtyped (spec, not fully implemented)
int | null          // Union type
func[int, int] return[int]      // Function type (type constructor)
func[int, int] return[int] | null   // Nullable function pointer
```

---

## 6. Declarations & Definitions

### 6.1 `use` — Module Import

Imports a standard library module by namespace path. Max depth is 3 levels.

```sigma
use[std.io];                        // Import io namespace
use[std.string];                    // Import string namespace
use[std.math as m];                 // Import with alias
```

Alias semantics: `use[std.io as iop]` makes the module available under **both**
the alias `iop` and its real name `io`. Every dispatch path resolves the
alias — op statements (`op iop.out[str][...]`), `eval` calls, expression-level
op calls (`expr[x] = mem.alloc[n]`), the `io.out`/`io.in` inline builtins, and
store-field access (`iop[rows]`, `mem.heap_start`). Import rules: the same
module can be imported under two *different* aliases (`use[std.io as iop]` +
`use[std.io as io2]` both resolve), but any duplicate where at least one import
is unaliased is rejected (`error[D024]`), and binding the *same* alias to two
different stores is rejected too (`error[D024]`) — see §26.5.

Worked example — aliases in action across all dispatch paths:

```sigma
// use[std.x as y] — module aliases
use[std.io as iop];        // io   → also available as iop
use[std.malloc as mem];    // malloc → also available as mem
use[std.string as str2];   // string → also available as str2

declare func[main()] {
    // alias in an eval call (dispatch op)
    eval mem.init[1048576];

    // alias in an expression-level op call
    expr[buf] = mem.alloc[64];

    // alias in an eval dispatch op (string store)
    eval str2.strncopy["aliased string op\n", buf, 64];

    // alias in an op statement — iop resolves to the io builtins
    op iop.out[str][buf];

    // the real name keeps working after aliasing
    op io.out[str]["real name works too\n"];

    eval mem.free[buf];
}
```

```
aliased string op
real name works too
```

Store-field access resolves through the alias the same way — the generated
label always uses the real store name. With `use[std.term as t]`, `t[rows]`
reads the same `var_term_rows` slot as `term[rows]`.

```sigma
use[std.term as t];

declare func[main()] {
    eval t.winsize[];
    expr[r] = t[rows];       // same as term[rows] — alias → real store label
    op io.out[int][r];
}
```

Notes:
- Aliases are compile-time only — they never appear in generated code; all
  calls are emitted against the real store's mangled labels.
- `use[std.io as iop]` followed by another `use[std.io]` still fails with
  `error[D024]`: the duplicate-import check compares the *paths*, so aliasing
  cannot smuggle in a second copy of the same module.
- Two *aliased* imports of the same module coexist: `use[std.io as iop]` +
  `use[std.io as io2]` register distinct names and both resolve to the `io`
  builtins (the shared real name is registered once).
- Binding the *same* alias to two different stores (`use[std.io as X]` +
  `use[std.fs as X]`) is rejected with `error[D024]` — `X` would be ambiguous.

The `use` declaration triggers the compiler to find, lex, and splice the
corresponding `.sig` file into the compilation unit before parsing. This is
done by `main.s`'s module splicer: the token stream is scanned for `use[...]`
clauses, and each referenced file is resolved (§17.3), lexed, and appended.
Every `.sig` file is a module — user files and stdlib files take the exact
same path — and a module may itself contain `use[...]` clauses, which are
spliced recursively (nested imports, §17.5). See §17 for the full module
system: resolution order, qualified access, dedup, cycles, and missing-module
behavior.

### 6.2 `store` — Structured Data Declaration

Stores are Sigma's struct-like data containers. They bundle fields (typed or untyped),
operations (ops), and functions into a named namespace.

```sigma
store[point] {
    var[x];                         // Untyped mutable field
    var[y];                         // Untyped mutable field
    int[z];                         // Typed field (immutable by default)
    mut int[w];                     // Typed mutable field
    
    declare op[reset()] {           // Operation bound to this store
        op set[x] = 0;
        op set[y] = 0;
    };
    
    declare func[sum()] return[int] {  // Function bound to this store
        x + y
    };
}
```

Fields declared with `var` are untyped (any value). Fields with a type keyword
(e.g., `int[name]`) are typed. The `mut` modifier makes a field mutable — without
it, fields are immutable by default.

Store fields are accessed via the store name prefix in generated code, becoming
`var_<store>_<field>` in the BSS section.

### 6.3 `const` — Immutable Constants

```sigma
const[int][max_size] = 1000;               // Typed constant
const[str][name] = "Sigma";                // String constant
const[bool][debug] = true;                 // Boolean constant
const[int | null][maybe] = null;           // Nullable constant
```

Constants are immutable bindings. They can appear at top level or inside blocks.
The type annotation is always required. Value must be a compile-time evaluable
expression (literal, or expression of literals).

Bitwise/shift expressions of literals fold at compile time
(`const[int][MASK] = (1 << 8) | 3`). If folding fails — an undefined
identifier or a division by zero in the initializer — the compiler reports
error P031 and keeps the original AST unchanged.

Constant values that are literals (int, bool, string) are emitted in the `.data`
section with their actual values pre-initialized. Non-literal constants get
zero-initialized BSS slots with runtime initialization.

### 6.4 `expr` — Expression Binding

```sigma
expr[x] = 42;                        // Bind x to 42
expr[y] = x + 10;                    // Bind y to computed value
expr[bp] = addr[buf];               // Bind bp to address of buf
```

Expression bindings are immutable, scoped to the enclosing block, and can reference
previous bindings. They are the primary way to name intermediate values in Sigma.

### 6.5 Top-Level `expr` — Global Scalars

At the top level (outside any function), `expr[x] = v` declares a **mutable global
scalar** — a real variable with a BSS slot that persists across functions:

```sigma
expr[g] = 63;            // literal initializer
expr[h2] = g * 2;        // initializer may reference earlier globals
expr[s] = "sigma";       // string globals work too

declare func[main]() return[void] {
    eval io.out[int][g];                       // 63
    limit[][g > 1][g &= g - 1] { ... };        // global compound update
};
```

Semantics:

- Initializers run **once, in declaration order, at the start of `main`** — before
  any other code. Any expression is allowed (literals, arithmetic, references to
  earlier globals, string literals). A `const` may be referenced when its value is a
  literal (non-literal `const` values are not runtime-initialized — pre-existing
  limitation).
- The name is registered as a mutable global symbol: functions can read it, and
  `=`/`+=`/`&=`/`<<=` etc. work on it (including in `limit` step slots, which
  reach the global compound-assign codegen path).
- Unlike top-level `const`, there is no declared type — the type is inferred from
  the initializer, exactly like a local `expr` binding.
- Inside a `store` `op` body, store-scoped naming takes precedence over global
  scalars (same pre-existing quirk as global `vec`s), so reference top-level globals
  from `func` bodies or `op`s outside stores.

---

## 7. Statements

### 7.1 Expression Statements

Any expression followed by `;` is a statement. The value is discarded:

```sigma
x + 1;
```

### 7.2 `op` Statements

Op statements have several forms:

```sigma
// Call an op from a namespace
op io.out[str]["hello"];

// Call a store-bound op
op vector.push[5];

// Mutation: set a variable
op set[x] = 42;

// Mutation with update operator
op set[x] = x + 1;

// Deref mutation: write through a pointer
op set[deref[ptr]] = 99;

// Field mutation on store field
op set[point[x]] = 100;

// Halt execution
op halt[];

// Halt with message (deprecated)
op halt["fatal error"];
```

The `op` keyword dispatches through the codegen's op table. For namespace ops
like `io.out`, the codegen looks up the store's declared ops and generates a
`call` to the corresponding label. For `set`, it generates the appropriate
load/store instructions (byte or qword depending on type).

### 7.3 `eval` Statements

Eval statements invoke functions or evaluate typed expressions:

```sigma
eval println[42];                    // Call function (any return)
eval sys_write[1, str, len];        // Call function (void return)
eval num math.integrate[e];          // Evaluate with type hint
eval sym loss[pred = 0.9];          // Symbolic evaluation
eval string.streq[a, b];            // Evaluate store operation and capture result
```

The eval type can be `num`, `sym`, `any`, `void`, or omitted (void). When the
eval is typed, the result can be captured via store brackets:

```sigma
eval string.streq[a, b];
expr[match] = string[result];       // Read result field from string store
```

This is how store-bound ops return values to callers — by writing to a designated
result field that the caller reads after the eval.

### 7.4 `return` Statement & Implicit Returns

```sigma
declare func[add(a, b)] return[int] {
    return[a + b];                   // Explicit return
};
```

Functions can also use implicit returns (the last expression without `;`):

```sigma
declare func[double(x)] return[int] {
    x * 2                           // Implicit return (no semicolon)
};
```

Implicit returns are represented as `AST_IMPLICIT_RETURN` nodes in the AST.

### 7.5 `break` Statement

Exits the innermost `limit` loop:

```sigma
limit[][i < 10][i += 1] {
    if[i == 5] {
        break;                       // Exit loop when i == 5
    };
};
```

Break is only valid inside a limit loop body. The semantic checker (`semantic.s`)
tracks loop depth and reports error S010 if break appears outside a loop.

---

## 8. Expressions

### 8.1 Literal Expressions

```sigma
42                  // Integer literal
3.14                // Float literal
"hello"             // String literal
true                // Boolean literal
false               // Boolean literal
null                // Null literal
infty               // Infinity
```

### 8.2 Identifier Expressions

```sigma
x                   // Variable / constant reference
```

### 8.3 Binary Expressions

```sigma
a + b               // Addition
a - b               // Subtraction
a * b               // Multiplication
a / b               // Integer division
a % b               // Modulo
a ^ b               // Exponentiation (spec)
a == b              // Equality (returns bool)
a != b              // Inequality (returns bool)
a < b               // Less than (returns bool)
a > b               // Greater than (returns bool)
a <= b              // Less or equal (returns bool)
a >= b              // Greater or equal (returns bool)
a & b               // Logical AND (returns bool)
a | b               // Logical OR (returns bool)
```

The result of arithmetic expressions is the left operand's type. Comparison
and logical operators always return `bool`.

### 8.4 Unary Expressions

```sigma
-x                  // Arithmetic negation
!x                  // Logical NOT
```

### 8.5 Member Access Expressions

```sigma
buf[i]              // Array/vector index
store[field]        // Store field access (from store instance)
p.x                 // Named field access (via typed param)
```

The bracket syntax `store[field]` on store instances is the primary way to
read store fields in expressions. The dot syntax `p.x` is a newer feature
for named field access on typed function parameters.

For vec elements, the index is evaluated and bounds-checked at runtime
when bounds checking is enabled.

### 8.6 Address & Dereference

```sigma
addr[x]             // Address of variable x (returns pointer)
addr[add]           // Address of function add (returns function pointer)
deref[ptr]          // Dereference pointer (byte access)
qword[ptr]          // Dereference pointer (qword access)
```

`addr[x]` creates a pointer (fat pointer: address + bounds for vec targets).
When the target is a *function*, `addr[add]` produces a **function pointer**
whose type is the function's signature (`func[..] return[..]`, § 5.3); it
can be bound to a typed `expr`, stored in a `func[..] | null` union, passed
as an argument, and called indirectly (§ 12.6). The semantic pass
cross-checks the signature so a typed bind rejects a mismatched function
(S037).

`deref[ptr]` reads/writes a single byte through the pointer.
`qword[ptr]` reads/writes a full qword (8 bytes) through the pointer.

Pointers to local (stack) variables are tracked by the semantic pass to prevent
escape — returning `addr[local_var]` or storing it into a global causes error S012/S013.

### 8.7 Store Instantiation

```sigma
expr[p] = point[x = 1, y = 2];      // Create store instance
expr[q] = point[x = 10, y = 20];    // Another instance
expr[r] = point[x += 1, y = 10, y += 5];  // compound field initializers
```

Store instances are inline struct literals. Each field assignment becomes an
`AST_ASSIGN_EXPR` node in the store instance. The codegen emits initialization
code to fill the store's BSS fields with the given values.

Field initializers accept the full set of update operators (`+=`, `-=`, `&=`,
`|=`, `^=`, `<<=`, `>>=`, § 13.5). The struct is zero-initialized first, so a
compound entry reads the slot's starting value (`0` if untouched) and writes
back the result — `point[x += 1]` sets `x` to `1`, and `point[x = 3, x <<= 4]`
produces slots `[3, 0]` because each entry is an independent slot filled left
to right.

Field values are type-checked by the semantic pass against the store's
declared field types: a plain `=` value that conflicts with the field type is
rejected (S011, like `op set[x] = v` in store op bodies), and a compound entry
requires a numeric target *and* value (S004, like `sem_op_set_compound_check`).
Untyped (`var[x]`) fields are plain qword slots and register as `int`, so they
get the same checks; `byte` fields accept `int` values (codegen truncates) and
`byte` values widen into `int` fields (no truncation). Union fields follow the
same rules per branch — `int|null` accepts `byte` (widening into the `int`
branch) and `byte|null` accepts `int` (truncating to the `byte` branch).
Unknown field names stay
permissive. Fields that hold store pointers are written `var[...]` too, so they
share the `int` typing — a known simplification (their values are usually
store instances, which resolve to ANY and pass).

### 8.8 Assign Expression (Limit Init/Step)

```sigma
i = 0                // Plain assignment
i += 1               // Increment
i -= 1               // Decrement
```

These appear in limit loop init and step slots. They also appear in store
instance field initializers (where all eight update operators are accepted,
§ 8.7) and field assign expressions.

---

## 9. Control Flow

### 9.1 `limit` — General-Purpose Loop

The `limit` construct is Sigma's primary loop mechanism. It has three bracket
slots (init, condition, step) and a body:

```sigma
limit[init][condition][step] {
    body
}
```

All three slots are optional:

```sigma
// For loop style: init, condition, step
limit[i = 0][i < 10][i += 1] {
    expr[x] = i * 2;
};

// While loop style: condition only
limit[][i < 10][] {
    expr[x] = i * 2;
    op set[i] = i + 1;
};

// Infinite loop: no init, no condition, no step
limit[][][] {
    // loop forever (use break to exit)
};
```

The init slot can declare a loop variable via `AST_ASSIGN_EXPR` which the
semantic pass registers as a mutable local.

The condition slot expects an expression. If omitted, the loop is unbounded
(compiler warning W001).

The step slot is evaluated after each body iteration.

### 9.2 `if`/`elif`/`else` — Conditionals

```sigma
if[condition] {
    body
} elif[condition2] {
    body2
} else {
    body3
};
```

The entire chain must be terminated with `;`. Each condition is an expression
(typically a comparison or boolean value). The `if` nodes form a linked list
via `next_ptr` — the first node is `if`, subsequent `elif`/`else` nodes are
chained.

Bare `else` without an `if` causes error P001.

### 9.3 `pred` — Predicate Arms

Predicate arms provide pattern-matching-like conditional execution within
a predicate chain:

```sigma
pred[bool][ca != cb] -> {
    op set[result] = 0;
    expr[done] = 1;
};
pred[bool][ca == 0] -> {
    op set[result] = 1;
    expr[done] = 1;
};
```

Each arm has a guard expression and a body block. The arrow `->` separates
the guard from the body. The type annotation (`bool`) is required.

### 9.4 `base` — Recursion Base Case

```sigma
base[x -> 0] {
    expr[result] = 1;
}
```

The `base` clause is the termination case for recursive functions. It specifies
a convergence target (e.g., `x -> 0` means "when x reaches 0") and a body to
execute at termination.

### 9.5 `match` — Value Dispatch

The `match` statement dispatches on a value against a list of cases. Each arm
is a bracket-delimited *pattern* followed by a brace-delimited body; `[]` is
the catch-all default arm. The whole statement is terminated with `;`:

```sigma
match[x] {
    [10]      { ... };       // single value
    [20, 21]  { ... };       // multi-value arm
    []        { ... };       // default / catch-all (must be last)
};
```

Execution semantics:

- **Discriminant evaluation**: the discriminant expression is evaluated
  *exactly once* and kept for all comparisons, even if it has side effects.
- **Equality dispatch**: a case matches when the discriminant is `==` to any
  value in its list. Arms are tried in order and fall through on no match; the
  first match runs and then control continues *after* the `match`.
- **Default arm**: `[]` is the catch-all. It must be the **last** arm — a
  default in any non-final position or more than one default is a parse error
  (`'[]' default arm must be the last arm in match`).
- **Empty match**: a `match` with no cases and no default is a semantic error
  (S016).
- **String matching**: string literals in a case list are compared by raw
  pointer/address equality — the same `==` semantics as strings elsewhere.
- **Locals in arms**: `var`/`mut`/`vec` declarations inside a case body get
  correct stack slots, including under arbitrary nesting (e.g. a `match`
  inside a `limit` inside an `if`).

#### 9.5.1 Range Patterns `[min..max]`

A range pattern matches any value in the *inclusive* interval. The endpoints
are ordinary expressions:

```sigma
match[age] {
    [0..12]   { ... };       // child
    [13..19]  { ... };       // teen
    [20..64]  { ... };       // adult
    []        { ... };       // 65+ or default
};
```

Ranges are lowered to inclusive bounds comparisons. The `..` is tokenized as
`TT_DOTDOT`.

#### 9.5.2 Guard Expressions `if [cond]`

A case can carry a guard that is evaluated only when the case pattern already
matched, enabling overlapping patterns:

```sigma
match[score] {
    [90..100] if [is_vip == 1] { ... };   // VIP high score
    [90..100]                  { ... };   // regular high score
    [50..89]  if [score >= 75] { ... };
    []                         { ... };
};
```

The guard is an optional `if` after the pattern, before the body. The semantic
pass type-checks the guard expression against the discriminant.

#### 9.5.3 Jump-Table Optimization

When a match is eligible, the codegen emits a direct **jump table** instead of
an equality chain. A match is eligible when:

1. It has at least 3 cases, each with exactly one value
2. Every value is an integer literal
3. The value span (`max − min ≤ 256`) and density (`span ≤ 4 × value count`)
   make a contiguous table worthwhile

The lowered form bounds-checks the discriminant (default if outside
`min`..`max`), subtracts the minimum, then jumps through a `.rodata` table of
qword targets — O(1) dispatch for dense key sets.

#### 9.5.4 Duplicate Values (W003)

Every case value must be distinct across the whole match. The semantic pass
tracks literal values it has already seen and emits warning
`W003: duplicate value in match case arm` when a value (int or string) appears
in more than one case.

#### 9.5.5 Reserved Word

`match` is a reserved word. Pre-existing programs that used `match` as a local
variable name (e.g. the hash-map tests) were renamed to `is_match`.

---

## 10. Memory Model & Pointers

### 10.1 Variable Storage

Sigma uses three storage classes:

1. **Global BSS** (`.bss` section): Top-level `const`, store fields, and `vec`
   declarations. All zero-initialized at program load. Named `var_<name>` in NASM.

2. **Stack** (via `sub rsp`, `mov [rbp + offset]`): Function-local variables
   (expr bindings, vec declarations, loop variables). Managed by the function
   prologue/epilogue.

3. **Data section** (`.data` section): Constants initialized with literal values
   (int, bool, string pointers). Pre-initialized at load time.

### 10.2 Fat Pointers (Bounds Checking)

When `addr[x]` is taken of a `vec[byte][x] size[N]`, the pointer includes both
the address and the length. Dereferences through the pointer check the index
against the bound. Out-of-bounds access prints "Bounds check failed" and exits.

### 10.3 Null Pointer Detection

Dereferencing a null pointer (`deref[null]`) triggers a runtime error:
"Null pointer dereference". The codegen emits null checks before every `deref`
and `qword` operation.

### 10.4 Pointer Escape Analysis

The semantic pass performs escape analysis to prevent dangling pointers:

- **S012**: Returning `addr[local]` from a function (local stack frame is gone)
- **S013**: Storing `addr[local]` into a global variable
- **S014**: Storing `addr[local]` through a deref
- **S015**: Passing `addr[local]` as an eval argument

These checks prevent the common C bug of returning a pointer to a stack-local buffer.

---

## 11. Stores & Store Instances

### 11.1 Store Declaration

Stores are key-value containers that combine state and behavior:

```sigma
store[counter] {
    var[count];                                    // State field
    
    declare op[init()] {                           // Initialization op
        op set[count] = 0;
    };
    
    declare op[inc()] {                            // Mutation op
        op set[count] = count + 1;
    };
    
    declare op[get()] {                            // Read-only op
        // result is available in counter[count] after call
    };
}
```

### 11.2 Store Instances

Multiple instances of a store can be created:

```sigma
expr[c1] = counter[count = 0];     // Instance c1
expr[c2] = counter[count = 100];   // Instance c2
```

Each instance allocates its own BSS slots, prefixed with `var_<name>_<field>`.

### 11.3 Store Field Access

Fields within a store are accessed using bracket notation:

```sigma
op set[counter[count]] = counter[count] + 1;
```

Or via the newer named field syntax (dot notation) on typed function parameters:

```sigma
declare func[process(p[counter])] {
    op set[p.count] = p.count + 1;
};
```

### 11.4 Store Dispatch Table

The codegen builds a store dispatch table (`store_op_table`) mapping
`(store_name, op_name)` pairs to `AST_OP_DECL` node pointers. When the compiler
sees `op store.op_name[...]`, it looks up the dispatch table and generates
a call to the corresponding store-prefixed label. Parameters are passed via
the store's BSS variables (not registers), using the store prefix for name
mangling.

### 11.5 Named Field Access (dot notation)

Newer than bracket access, dot notation allows reading and writing store fields
through typed function parameters. (Dot is now the *unified* access operator —
see §16.5 for the full model covering module members, store globals and
instance fields, and the deprecated `::` alias).

```sigma
// Declaration
declare func[move(p[point], dx, dy)] {
    op set[p.x] = p.x + dx;         // Write via dot
    op set[p.y] = p.y + dy;
    expr[sum] = p.x + p.y;          // Read via dot
};
```

This is supported for both reads and writes, including nested dot access
(`outer.inner.x`), in arithmetic expressions, if conditions, and function
arguments.

`op set` writes on dot targets may also use the compound update operators
(`op set[p.x] += 5`, `op set[outer.inner.x] |= 8`) — see § 13.5.

---

## 12. Functions

### 12.1 Function Declaration

```sigma
declare func[name(param1, param2)] return[type] {
    body
};
```

Functions are declared at top level (or inside stores). Parameters are
positional and can have optional type annotations:

```sigma
declare func[add(a[int], b[int])] return[int] {
    a + b
};
```

### 12.2 Function Parameters with Types

When a parameter has a type that matches a store name, it becomes a "typed param"
enabling named field access via dot notation:

```sigma
declare func[draw(p[point], color[str])] {
    op set[p.x] = p.x + 1;          // dot access works
    op set[p.y] = p.y + 1;
};
```

The type annotation registers the parameter in the `store_inst_table` so the
codegen knows that `p.x` refers to a field of the `point` store.

**Store-op parameters** support the same annotations. A store op can take a
store instance (`declare op[callp(p[reg])]`) or a function pointer
(`declare op[apply(f[func[int, int] return[int]])]`), and its body can call
through them directly:

```sigma
store[reg] {
    const[func[int, int] return[int]][cb] = addr[add];
    declare op[callp(p[reg])] { expr[r] = p.cb[10, 5]; r };  // direct call
    declare op[apply(f[func[int, int] return[int]])] { expr[r] = f[10, 5]; r };
}
```

Both forms are signature-checked inside the op body (S008 arity, S007 arg
types), and the registrations are scoped per op so same-named plain vars in
other ops or functions never interfere.

### 12.3 Calling Functions

Functions are called via `eval`:

```sigma
expr[result] = add[3, 4];           // Capture return value in expr
eval add[3, 4];                     // Discard return value
```

### 12.4 Function Recursion

Functions can be recursive. A trailing `return` keyword after the body marks
the function as recursive:

```sigma
declare func[factorial(n)] return[int] {
    if[n <= 1] {
        return[1];
    };
    n * factorial[n - 1]
} return;                            // Trailing 'return' marks as recursive
```

Recursive functions save the return address on the stack and allocate
per-call stack frames.

### 12.5 Calling Convention

The Sigma ABI for function calls:
- Parameters 1-6 are passed in registers: `rdi`, `rsi`, `rdx`, `rcx`, `r8`, `r9`
- Return value is left in `rax`
- Stack is managed by the callee (prologue saves `rbp`, `sub rsp, N`)
- Callee-saved registers are preserved by the caller via `push`/`pop`

### 12.6 Function Pointers

A function signature is a first-class type (`func[<param types>] return[<ret>]`,
§ 5.3), and `addr[funcname]` produces a value of that type. Function pointers
support binding, rebinding, indirect calls, and higher-order passing:

```sigma
declare func[add(a[int], b[int])] return[int] {
    return a + b;
};

declare func[sub(a[int], b[int])] return[int] {
    return a - b;
};

// Higher-order: accept a function pointer as a parameter and call it.
declare func[apply(f[func[int, int] return[int]], x[int], y[int])] return[int] {
    return f[x, y];
};

declare func[main()] {
    // Typed expr bind — the declared func type must match addr's target.
    mut expr[func[int, int] return[int]][fp] = addr[add];

    // Indirect call at statement level (result discarded) ...
    eval fp[20, 22];

    // ... and at expression level (result captured).
    expr[r] = fp[10, 5];
    op io.out[int][r];          // 15

    // Rebind to a different function with the same signature.
    op set[fp] = addr[sub];
    op io.out[int][fp[30, 8]];  // 22

    // Pass a function pointer as an argument (also inline: apply[addr[add],..]).
    expr[r3] = apply[fp, 100, 40];
    op io.out[int][r3];         // 60

    // Nullable function pointers: func[..] | null, null-checked at call.
    expr[func[int, int] return[int] | null][nul] = null;
    eval nul[1, 2];             // runtime: "Null pointer dereference"
};
```

Semantics:

- `addr[funcname]` requires the target to be a declared function; the
  resulting type is its exact signature (`KIND_FUNC` in the type graph).
- Indirect calls (`fp[args]` / `eval fp[args]`) are type-checked exactly
  like direct calls — argument count (S008) and argument types (S007) are
  validated against the pointer's signature.
- A typed bind `expr[func[..] return[..]][name] = addr[other]` verifies the
  signature matches and reports **S037** otherwise.
- An *untyped* bind whose initializer is `addr[func]` — or a bare identifier
  that is itself a known function pointer (`expr[g] = fp;`) — also registers
  as a func var, so copies keep the indirect-call semantics.
- **Func-typed store fields**: a store may declare a function-pointer field
  (`func[..] return[..] [handler]`), write it with `op set[store[field]] =
  addr[f]`, read it (`expr[fp] = store[field]`), and call it **directly** via
  `store[field][args]`. Direct field calls are type-checked exactly like
  func-var calls (S007/S008) and emit the same runtime null check.
- **Consts of func type**: `const[func[..] return[..]][cb] = addr[add]` emits
  `var_cb: dq add` in `.data` (initialized at load time) and registers `cb`
  as a global func var, so `cb[args]` / `eval cb[args]` call indirectly from
  any function and copies to locals keep indirect-call semantics. The const
  stays immutable (S009 on `op set[cb] = ...`); a func-typed const
  initialized to `null` (`func[..] | null`) is a null-checked call target.
  Function-body consts are runtime-initialized at their declaration point
  (store-prefixed slots inside store ops), so a body `const[func..][cb] =
  addr[add]` is a live indirect-call target too.
- **Store-scoped func consts**: a store body may declare
  `const[func[..] return[..]][cb] = addr[add]` — the constant becomes a
  store field: read it (`expr[fp] = reg[cb]`), call it **directly**
  (`reg[cb][args]`, type-checked like any indirect call), or copy it to a
  local. A `addr[func]` initializer emits `var_<store>_<cb>: dq <func>` in
  `.data`; the value is immutable (S009 on `op set[reg[cb]] = ...`), and a
  `func[..] | null` store const initialized to `null` is a null-checked
  call target. The pair is also registered in the store-field type table, so
  writes and type checks behave like any other typed store field.
- **Store consts in store instances**: a func-typed store const can be used
  as a store-instance field initializer — `expr[p] = reg[cb = addr[add]]`
  stores the pointer in the instance's slot, and the dot access `p.cb` reads
  it back (the field-offset walker counts const fields alongside `var`/typed
  fields). A copy to a typed or untyped local (`expr[fp] = p.cb`) registers
  as an indirect-call target, so `fp[args]` dispatches through the
  instance's pointer — each instance can hold a different handler.
  Signature mismatches in the initializer are rejected (S011, same check as
  store-field writes); the instance copy itself stays a writable local
  struct (S009 guards the store's own const slot, not instance copies).
- **Mutable store func consts**: prefixing the const with `mut`
  (`mut const[func[..] return[..]][cb] = addr[add]`) makes the slot
  rebindable at runtime, exactly like a mutable func field: `op set[reg[cb]]
  = addr[sub]` rebinds it, and `reg[cb][args]` dispatches through the
  current handler (the `.data` initializer remains the default). Mutability
  only lifts the S009 gate — rebinds are still signature-checked (S011 on a
  wrong-signature function). An ordinary (non-`mut`) store const write
  stays S009.
- **Direct calls through instance fields**: a func-typed store field (const
  or `var`/`mut` field) can be called **directly on the instance** without
  copying  to a local first — `expr[r] = p.cb[10, 5]` resolves `p` to its
  store via a per-function instance table (recorded from `expr[p] =
  reg[..]` binds), loads the field slot, null-checks, and dispatches. These
  direct calls are type-checked like every other indirect call — argument
  count (S008) and argument types (S007) are validated against the field's
  declared signature — and work nested inside larger expressions. The
  instance table is per-function scoped (reset at each function prologue),
  so a plain same-named variable in another function is never
  misclassified as a store instance. **Nested chains** work too:
  `expr[r] = p.inner.cb[10, 5]` follows a store-typed instance field
  (`inner`) to the nested instance and dispatches through its func field
  (`cb`) — the func field's store is resolved by the level-below field name
  (the same name convention `walk_member_chain` uses for chained reads), so
  arbitrary-depth chains like `p.mid.leaf.cb[args]` compile to the chained
  slot reads plus a null-checked `call rax`, with the same S008/S007
  signature checking. Invoking a **non-function** field — `p.inner.x[10, 5]`
  where `x` is an int/byte slot — is reported precisely as **S038**
  ("cannot call a non-function field", naming the field's type)  instead of
  falling through to the array-indexing C027; vec-field reads
  (`p.inner.lst[i]`) keep the permissive path. **Nullable func fields**
  (`func[...] | null`) resolve to union types, so they are exempt from S038
  and stay callable — and the call is routed through the same signature
  check as a plain func field, so wrong-arity (S008) or wrong-typed (S007)
  arguments on a nullable func field are still caught (both single-level
  `p.cb[args]` and nested `p.inner.cb[args]`). **Writes rebind handlers
  through the same chains**: `op set[p.cb] = addr[sub]` and the nested
  `op set[p.inner.cb] = addr[sub]` (also inside store-op bodies on a
  `p[reg]` param) store the new function pointer into the instance slot,
  null-checked through the chain, so the next direct call dispatches the
  new handler. Dot-form writes get S011 signature parity with the bracket
  form — a wrong-signature rebind (`addr[add2]` with a 1-arg func) is
  rejected with `error[S011]: Store field type mismatch` naming the
  resolved field (`'inner.cb'`), while non-func dot-form writes keep their
  permissive behavior. Store-typed *parameters* (`callp(p[reg])`) also
  register in the per-function table, so `p.cb[args]` (and nested
  `p.inner.cb[args]`) on a parameter dispatches and is signature-checked
  just like a local instance (S008/S007); func-typed parameters stay func
  vars and are never registered as instances. **Store-op parameters** take
  the same type annotations (`declare op[callp(p[reg])]` and
  `declare op[apply(f[func[int, int] return[int]])]`): store-typed op
  params register in a per-op instance table so `p.cb[args]` dispatches
  inside op bodies, and func-typed op params register in `func_var_table`
  scoped to the op's own name so `f[args]` is an indirect call (emission
  scopes op bodies to the op name; store-level func vars live in
  `func_field_table` keyed by (store, field), so bare names are not
  visible inside op bodies). Both are signature-checked inside op bodies
  with full S008/S007 parity, and the tables are per-op scoped so
  same-named plain vars in other ops or functions never interfere.
- Calls through a null function pointer trap at runtime with
  "Null pointer dereference" — the codegen emits a null check before every
  indirect `call rax`.
- `ptr[func[..]]` is illegal — `ptr` is an opaque pointer type, never a type
  constructor (P001 with a hint).
- On any codegen error — including unresolved member operations — the
  compiler discards the partially-written `output.s` instead of leaving a
  truncated file that would assemble into a broken binary.

Func-var registration is **per-function scoped**: entries are tagged with
their declaring function, so a func-typed name reused for a plain variable in
*another* function stays an ordinary array/vec at its `name[args]` call sites
(`test_func_ptr_scoped.sig`). Top-level func-typed globals are visible from
every function; a local plain var shadowing a same-named top-level func
pointer is not tracked (globals are visible everywhere by design).

---

## 13. Operators (Ops)

### 13.1 Op Declaration

Ops are lightweight callable units (like functions) that are typically bound
to a store:

```sigma
declare op[reset()] {
    op set[x] = 0;
    op set[y] = 0;
};
```

### 13.2 Op Body Types

Ops can have three forms of body:

**Block body**: Multiple statements in braces:
```sigma
declare op[reset()] {
    expr[tmp] = x;
    op set[x] = y;
    op set[y] = tmp;
};
```

**Expression body**: A single expression (returns value via result field):
```sigma
declare op[double(x)] = x * 2;
```

**Assembly body** (`@asm`): Raw NASM code:
```sigma
declare op[sys_write(fd, buf, len)] = @asm {
    mov rax, 1
    syscall
};
```

### 13.3 Calling Ops

Ops bound to a store are called via namespace syntax:

```sigma
op io.out[str]["hello"];            // Call io's out op
op io.println[42];                  // Call io's println op
```

Ops from store instances are called via dispatch:

```sigma
op counter.inc[];                   // Call inc op on the counter store
```

### 13.4 Op Set — Mutation

The `op set` form is the primary mutation primitive:

```sigma
op set[x] = 42;                     // Assign to variable x
op set[x] = x + 1;                  // Read-modify-write
op set[deref[ptr]] = 99;            // Write through pointer
op set[point[x]] = 100;             // Write to store field
op set[p.x] = 42;                   // Write to named field (dot syntax)
```

### 13.5 Compound Update Operators

Beyond plain `=`, `op set` targets accept the update operators `+=`, `-=`,
`&=`, `|=`, `^=`, `<<=`, `>>=`. Each is a read-modify-write: the current
value is read, the operation applied, and the result stored back — all in
one statement.

```sigma
op set[flags] |= 1;         // set bit 0 — mark dirty
op set[flags] &= ~1;        // clear bit 0 — save complete
op set[capa] <<= 1;         // double buffer capacity
op set[cx] += 1;            // cursor right
op set[lst[i]] += 1;        // compound on a vec element (line-table shift)
op set[lst[i]] |= 8;        // set bit 3 of a line start
op set[p.x] += 5;           // compound on a named field (dot target)
op set[outer.inner.x] |= 8; // compound on a chained dot target
```

Compound updates work on `var`/typed store fields, `mut expr` locals,
vec-element / member-access targets, dot-notation named fields (`p.x`, including
chained `outer.inner.x`), and store-instance field initializers
(`expr[p] = point[x += 1]`, § 8.7 — the struct is zero-initialized first, so a
compound reads its slot's starting value). Bitwise compounds (`&=`, `|=`, `^=`,
`<<=`, `>>=`) and `+=`/`-=` require an `int`-typed target — a `str` field or
`vec[str]` element is rejected (S004/S011), matching the limit-step rule.
Store op bodies get the same checks (§ 20.6). The int-target check covers
identifier, vec-element, and store-field targets; dot-notation targets
(`p.x`) are currently unchecked — like all dot access, the semantic pass
resolves them to ANY because store-typed values aren't tracked in the type
system.

**Tests:** `test_should_pass_op_set_compound_bitwise.sig` (trace `1041168`),
`test_should_pass_op_set_compound_vec_int.sig`,
`test_should_pass_member_compound_ops.sig` (trace `280`),
`test_should_pass_member_compound_byte_field.sig` (trace `32446`),
`test_should_pass_store_op_compound_vec_int.sig`,
`test_should_pass_field_assign_compound.sig` (dot + chained-dot, trace
`15,10,60,5,13,0,60,8`); failures
`test_should_fail_op_set_compound_str_target.sig`,
`test_should_fail_op_set_compound_str_plusminus.sig` (S004).

---

## 14. Built-in I/O & Variadic Calls

### 14.1 I/O Operations

The `std.io` store provides:

- `io.out[str][s]` — Print string to stdout
- `io.out[int][n]` — Print integer to stdout
- `io.out[byte][b]` — Print single byte to stdout
- `io.out[bool][b]` — Print boolean (0 or 1) to stdout
- `io.println[...]` — Print with newline
- `io.err` variants — Print to stderr
- `io.in[...]` — Read from stdin
- `io.print[n]` — Print integer to stdout (with itoa)
- `io.readln[buf, len]` — Read line from stdin

### 14.2 Variadic I/O

The I/O operations support variadic type/value pairs in bracket slots:

```sigma
op io.out[str]["x = "][int][42][str]["\n"];
op io.println[int][99][str][" items"];
```

Each type/value pair is processed left to right. The type tag (`str`, `int`,
`byte`, `bool`) determines how the following value is formatted.

For input:

```sigma
// Read int, byte, bool from stdin
op io.in[int][x_ptr][byte][b_ptr][bool][flag_ptr];
```

The variadic parsing expects an even number of arguments (type-value pairs).
The `str` type must always be followed by `len`:

```sigma
op io.in[str][buf][len][max_len];
```

### 14.3 Namespace I/O Resolution

The codegen handles `io.out`/`io.in`/`io.err`/`io.println` by directly emitting
inlined syscall code rather than calling through the dispatch table — these are
the "built-in" ops that the compiler recognizes by name.

---

## 15. Standard Library

The standard library lives in `std/` and is imported with `use[std.X]`.
Stdlib files are ordinary modules — no special treatment — resolved through
the `std/<path>.sig` search-path candidate (§17.3), and they may import other
modules themselves (§17.5).

The stdlib is split into **composable submodules**: raw syscalls live once in
`std/sys.sig` (imported by io, fs, malloc, term), byte-buffer primitives live
in `std/vec.sig` (imported by string), and each higher-level store keeps its
own state, dispatching to the submodules through plain `use[...]` resolution:

```
        ┌──────── std/io.sig ────────┐
        │  (strlen, out, print, in…) │
        └────────────┬───────────────┘
                     │ use[sys]
        ┌──────── std/sys.sig ───────┐
        │  stateless syscalls:       │  sys.sys_write / sys.sys_read /
        │  write, read, open, close, │  sys.sys_open / sys.sys_fstat /
        │  fstat, mmap, munmap,      │  sys.sys_mmap / sys.sys_lseek /
        │  lseek, ftruncate, ioctl   │  sys.sys_ftruncate / sys.sys_ioctl
        └────────────────────────────┘

        ┌──────── std/string.sig ────┐   ┌──────── std/vec.sig ────────┐
        │  (streq, strcat, strtok…)  │──▶│  byte-buffer primitives:   │
        │  slen delegates to         │use[vec]│  fill(buf,len,b),     │
        │  vec.strlen                │   │  strlen(s) → vec[result]   │
        └────────────────────────────┘   └────────────────────────────┘
```

`std/sys.sig` and `std/vec.sig` are described in §15.7 and §15.8 below.
Because a module's name is just a word, keyword spellings work as module
names too — `use[vec]` imports `std/vec.sig` even though `vec` is the
language's vector-declaration keyword.

### 15.1 `std.io` — I/O Primitives

File: `std/io.sig` (imports `use[sys]`)

Provides:
- `strlen(s)` — Compute null-terminated string length
- `out(s)` — Print string to stdout
- `err_out(s)` — Print string to stderr
- `itoa_write(n, buf_end)` — Integer to ASCII (shared helper)
- `print(n)` — Print integer to stdout via itoa
- `err_print(n)` — Print integer to stderr
- `println(n)` — Print integer + newline
- `err_println(n)` — Print integer + newline to stderr
- `in(buf, len)` — Read raw bytes from stdin
- `readln(buf, len)` — Read line from stdin (strips newline)
- `bufinit(src, len)` — Initialize buffer reader
- `bufreadln(dst, dst_size)` — Read line from buffer
- `in_str(buf, len)` — Alias for readln
- `in_int(buf, len, x_ptr)` — Read line and parse integer

### 15.2 `std/string.sig` — String Operations

File: `std/string.sig` (imports `use[vec]`)

Provides:
- `streq(a, b)` — Compare two null-terminated strings (result in `string[result]`)
- `slen(s)` — Get string length (result in `string[len]`); delegates the
  byte count to the byte-buffer primitive `vec.strlen` (§15.8)
- `strcopy(src, dst)` — Copy string
- `strcat(dst, src)` — Concatenate strings
- `strtok(src, dst, pos)` — Tokenize string by whitespace
- `strchr(s, c)` — Find first occurrence of byte c (result in `string[result]`, or -1)
- `strncmp(a, b, n)` — Compare first n bytes (result in `string[result]`)
- `strncopy(src, dst, n)` — Bounded copy of at most n bytes
- `strsub(src, dst, start, n)` — Copy substring into dst
- `strins(dst, pos, c)` — Insert byte c at position pos
- `strdel(dst, pos)` — Delete byte at position pos

Implementation notes: `streq`, `strcopy`, and `strcat` use `if`/`elif`
chains and `strtok` uses `match[]` arms (replacing the older `pred[]`
arms). `streq` was fixed so a byte mismatch always wins over reaching the
end of the first string — `streq("", "x")` is now `0` (it was `1` because
both old pred arms ran); `tests/test_string_streq.sig` pins this
regression.

### 15.3 Arena Allocator (inline pattern — not a stdlib module)

There is **no `std/arena.sig`** — the bump allocator is an inline pattern
demonstrated by `tests/test_arena_allocator.sig`: a `vec[int]` used as a
qword memory pool, with `pool[0]` as the allocation counter and data slots
starting at `pool[1]`.

- `op set[pool[0]] = 1;` — initialize counter (data starts at slot 1)
- `expr[idx] = pool[0]; op set[pool[0]] += n;` — allocate n qwords
- `op set[pool[idx]] = val;` — write qword at pool index

Vec element access gives 64-bit load/store with bounds checking for free —
no `@asm` or raw pointer arithmetic required.

### 15.4 `std/fs.sig` — Filesystem

File: `std/fs.sig` (imports `use[sys]`)

The raw syscalls (`sys_open`, `sys_fstat`, `sys_mmap`, `sys_munmap`,
`sys_lseek`, `sys_ftruncate`, plus `sys_write`/`sys_read` used by `fwrite`/
`fread`) live in `std/sys` (§15.7) and return their results in `rax`;
`fs` keeps its own state fields and stores the results there.

Provides:
- `open(path)` — Open file read-only
- `close()` — Close file
- `load(path)` — Open + fstat + mmap
- `unload()` — munmap + close
- `fopen(path, flags, mode)` — Open with explicit flags/mode
- `fwrite(buf, len)` — Write at file cursor (`fs[bytes_written]`)
- `fread(buf, len)` — Read into buf, null-terminated (`fs[bytes_read]`)
- `fseek(offset, whence)` — Reposition cursor (0=SET, 1=CUR, 2=END)
- `truncate(len)` — Truncate current file to len bytes
- `write_file(path, buf, len)` — Overwrite/create file in one call

Common open flags: `O_RDONLY=0`, `O_WRONLY=1`, `O_RDWR=2`, `O_CREAT=64`,
`O_TRUNC=512`, `O_APPEND=1024`. `write_file` uses `O_WRONLY|O_CREAT|O_TRUNC`
plus an explicit `ftruncate(0)` because QEMU user-mode emulation ignores
`O_TRUNC`.

### 15.5 `std/malloc.sig` — Heap Allocator

File: `std/malloc.sig`

A first-fit free-list heap allocator backed by Linux `mmap` (via
`sys.sys_mmap` from `std/sys`, §15.7):
- `malloc.init(n)` — mmap heap of n bytes
- `malloc.alloc(n)` — First-fit allocation with block splitting
- `malloc.free(p)` — Free with coalescing of adjacent free blocks

**Block header:** 16 bytes = qword size + qword next pointer. Each block includes a header storing its size (with low bit as free/used flag) and a pointer to the next free block.

### 15.6 `std/term.sig` — Raw-Mode Terminal

File: `std/term.sig` (imports `use[sys]`)

Full-screen TUI primitives via raw `termios` ioctls (no libc). The `@asm`
bodies set up their registers and `call sys_sys_ioctl` / `sys_sys_read` /
`sys_sys_write` in `std/sys` (§15.7) instead of inlining the syscalls:

- `rawon()` — Save termios, enter raw mode (no echo, no line buffering,
  `ISIG|ICANON|ECHO` cleared, `VMIN=1`, `VTIME=0`)
- `rawoff()` — Restore the saved termios
- `getkey()` — Read one key into `term[key]` (decodes ESC sequences)
- `winsize()` — Terminal dimensions in `term[rows]` / `term[cols]`
- `write(s)` — Write a null-terminated string to stdout
- `clear()`, `home()`, `move(r, c)` — Cursor/clear ANSI escapes
- `hide_cursor()`, `show_cursor()` — Cursor visibility

Key codes from `getkey()`:
- `0-255` — raw byte (Enter=10, Tab=9, Backspace=127, Ctrl+Q=17, Esc=27...)
- `1000-1003` — up, down, right, left
- `1004/1005` — home, end (`\x1b[H/F` and `\x1b[1~/4~`)
- `1006-1008` — pgup, pgdn, delete (`\x1b[5~/6~/3~`)

Implementation notes: termios flag manipulation lives in `@asm` bodies
(Sigma has no bitwise operators); kernel termios is 36 bytes with `VMIN` at
offset 23 and `VTIME` at 22; ioctl constants `TCGETS=0x5401`,
`TCSETS=0x5402`, `TIOCGWINSZ=0x5413`. `getkey()` temporarily switches to
`VMIN=0`/`VTIME=1` (100ms) while reading escape-sequence bytes, so a lone
ESC returns 27 instead of blocking. Interactive verification lives in
`tests/term_driver.sig`, which is intentionally not picked up by the
`tests/test_*.sig` glob.

### 15.7 `std/sys.sig` — Composable Syscall Submodule

File: `std/sys.sig`

Stateless Linux syscall wrappers — the shared low-level layer for io, fs,
malloc and term. Every op passes its arguments straight through to the
kernel in SysV registers and returns the syscall's result in `rax`, so
callers bind it with `expr[x] = sys.sys_open[...]` or discard it with
`eval`. No state lives here; each importing store keeps its own fields.

- `sys_write(fd, buf, len)` — syscall 1 (returns bytes written)
- `sys_read(fd, buf, len)` — syscall 0 (returns byte count, 0 = EOF)
- `sys_open(path, flags, mode)` — syscall 2 (returns fd or -errno)
- `sys_close(fd)` — syscall 3
- `sys_fstat(fd, buf)` — syscall 5 (fills 144-byte struct stat)
- `sys_mmap(base, len, prot, flags, fd, off)` — syscall 9
- `sys_munmap(ptr, len)` — syscall 11
- `sys_lseek(fd, offset, whence)` — syscall 8 (returns new offset)
- `sys_ftruncate(fd, length)` — syscall 77
- `sys_ioctl(fd, req, arg)` — syscall 16

Import directly with `use[std.sys]` (e.g. `tests/test_fs_sys_open_close.sig`
calls `sys.sys_open` / `sys.sys_close` straight from a program).

### 15.8 `std/vec.sig` — Byte-Buffer Submodule

File: `std/vec.sig`

Generic byte-buffer primitives that higher-level stores build on — nothing
here knows about strings, files or terminals, it just reads and writes raw
bytes through pointers. The store is named `vec`, which is also the
language's vector-declaration keyword; module names are words, so keywords
work as names with no special treatment (§17.1).

- `fill(buf, len, b)` — Write byte b into the first len bytes of buf
- `strlen(s)` — Count bytes before the null terminator (result in `vec[result]`)

`std/string.sig` imports it with `use[vec]` and `slen` delegates to
`vec.strlen`. `tests/test_should_pass_module_compose.sig` verifies the whole
chain end-to-end: `main → std/string → std/vec` and `main → std/io →
std/sys`, all via plain `use[...]` resolution.

---

## 16. Features & Capabilities

This section catalogs the major features of Sigma as demonstrated by the
language's test suite and example programs. Each feature is verified by
specific test files in the `tests/` and `programs/` directories.

### 16.1 Zero-Runtime Architecture

Sigma executables have **no runtime startup, no libc dependency, no garbage
collector, and no hidden allocations**. The `_start` entry point is generated
directly by the compiler. All syscalls (read, write, open, mmap, exit) are
made through inline `@asm` blocks or the standard library wrappers.

**Tests:** All passing tests demonstrate this — every compiled binary is a
standalone ELF64 that makes direct Linux syscalls.

### 16.2 Bracket-Delimited Syntax

Sigma uses a distinctive `[][][]` bracket pattern for control flow and
type annotations:

```sigma
limit[i = 0][i < 10][i += 1] { body }
if[condition] { body } elif[cond2] { body } else { body };
declare func[name(params)] return[type] { body }
vec[byte][buf] size[64];
op io.out[str]["hello"];
```

**Tests:** Every `.sig` file demonstrates this syntax.

### 16.3 Static Type System

Primitive types (`int`, `byte`, `bool`, `str`, `float`, `void`, `null`, `ptr`)
with compile-time type checking. Union types via `|` syntax for nullable values.

```sigma
expr[x] = 42;                       // int (inferred)
const[int][max] = 100;              // explicit typed constant
declare func[add(a, b)] return[int]; // typed return
```

**Tests:** `test_eval_typed.sig`, `test_eval_typed_annotations.sig`,
`test_const_nullable_union.sig`

### 16.4 Store System with Dispatch

The store is Sigma's fundamental unit of modular state and behavior. Stores
bundle fields (`var`), operations (`declare op`), and functions into named
namespaces with dispatch tables.

```sigma
store[counter] {
    var[count];
    declare op[inc()] { op set[count] = count + 1; };
}
```

**Tests:** `test_dispatch.sig`, `test_dispatch_block.sig`,
`test_store_dispatch_multi_param.sig`, `test_store_dispatch_5_param.sig`,
`test_store_dispatch_6_param.sig`, `test_store_dispatch_two_stores.sig`,
`test_store_dispatch_block_local_var.sig`

### 16.5 Unified Access Model — Dot Access, Imports & Visibility (`::` deprecated)

Phase 4 unified **all** member access on the dot operator (`.`). `.` is *the*
access operator; a dotted access resolves in this order:

1. **Imported module member** — `math.abs`, `math.PI`, `math.vec[1]`.
   All five top-level member kinds resolve identically through dot
   (Step 6.2 parity): funcs in call position (`mod.f[args]`), and consts,
   expr binds, preds and vecs in read position (`mod.member`). Vecs also
   support qualified *indexed* reads (`mod.vec[i]` — resolved through the
   module member lookup so the mangled buffer slot is used, with bounds
   checking). A module's own funcs may reference its (even private) members
   by plain name, including `vec[i]` indexing. **Aliases are transparent:**
   `use[math as m]` binds `m` in every position — `m.abs[-5]` (call),
   `m.PI` (read), `m.vec[i]` (indexed read) and `m.mathbox.op[...]`
   (module store-op chain) all resolve to the real module, and `error[C040]`
   still applies to private module members reached through the alias. The
   namespace is the last import path component, paths are capped at 3
   components (`use[a.b.c]`, deeper is `error[D001]`), and imports resolve
   importer-relative first, then CWD, then `std/` — full rules in
   §17.2–§17.8.
2. **Store global variable** — `malloc.heap_start`, `mem.heap_start` (the
   address of a public store variable, formerly `malloc::heap_start`).
3. **Instance field** — `p.x`. Store fields are read and written through
   typed function parameters with dot notation, enabling ergonomic field
   access across function boundaries (e.g. `op set[p.x] = p.x + dx;`).

```sigma
expr[r] = math.abs[-5];           // 1. module func
expr[pi] = math.PI;               // 1. module const
expr[v] = math.vec[1];            // 1. module vec element (indexed read)
expr[hs] = qword[malloc.heap_start];   // 2. read store global
expr[p] = malloc.heap_start;           // 2. address-of store global
op set[qword[malloc.heap_start]] = 42; // 2. write store global
expr[y] = point.x;                // 3. instance field
```

**Visibility.** Store fields default to **private**; `public` exposes them
for `.` access (enforced as `error[C036]`). Module members are **public by
default**; `private` restricts them — enforcement is `error[C040]` in *every*
position — qualified reads, qualified calls, and indexed reads alike,
including through `use[... as ...]` aliases:

```sigma
store[mystore] {
    public var[open];     // accessible via .
    var[secret];          // private — dot access is C036
}
```

**Diagnostics.** A base that IS a declared store but has no such global var
is `error[C029]` (works for same-file, imported and aliased stores, and
instance fields); a base that is neither a store nor an instance is
`error[C028]`.

**`::` is deprecated (W004).** The double-colon form still parses and
resolves exactly like `.` (a store global, module member, or store-op
chain — `math::abs`, `malloc::heap_start`, `math::mathbox::op`) but emits
`warning[W004]: '::' is deprecated — use '.' (dot) for all access` once per
compile. There is no dedicated code for a same-file store var: a same-file
store var is just as reachable via dot as an imported one (private store
global vars are `error[C036]` via dot or `::`; private module members are
`error[C040]`). The `::` alias's final fate is decided during bootstrap; for
now `.` is the canonical form and `::` the compatibility alias.

**Tests:** `test_field_read_basic.sig`, `test_field_write_named.sig`,
`test_field_arithmetic.sig`, `test_field_if_condition.sig`,
`test_field_func_arg.sig`, `test_field_func_chain.sig`,
`test_field_nested_access.sig`, `test_field_two_instances.sig`,
`test_field_stress.sig` (comprehensive 10-part stress test),
`test_store_dot_static_field.sig`,
`test_should_pass_use_alias_dot_field.sig`,
`test_should_pass_module_member_kinds.sig`,
`test_should_pass_module_alias_members.sig`,
`test_should_pass_module_double_colon.sig` (kept on `::` for W004 + alias
regression coverage), `test_should_fail_private_field_access.sig`,
`test_should_fail_module_private_const.sig`,
`test_should_fail_module_private_expr.sig`,
`test_should_fail_module_private_vec_index.sig`,
`test_should_fail_module_alias_private.sig`,
`test_should_fail_double_colon_private_vec.sig`, and the
`test_should_fail_store_dot_*` fixtures.

### 16.6 Store Field Initializers

Store variables can have compile-time initial values:

```sigma
store[config] {
    public var[x] = 42;   // initialized to 42 at load time
    public var[y] = 99;   // initialized to 99
    public var[z];        // no initializer — defaults to 0
}
```

**Tests:** `test_store_field_initializer.sig`

### 16.7 Expression-Body Store Ops

Ops can have a single-expression body for concise definitions:

```sigma
declare op[double(x)] = x * 2;
```

**Tests:** `test_store_dispatch_expr_body_multi_param.sig`

### 16.8 Compile-Time Constant Expressions

Constant expressions are evaluated at compile time, supporting arithmetic,
unary minus, and bitwise/shift ops (`&`, `|`, `^`, `<<`, `>>`, `~`). Used
for vec sizes and const initializers. A fold that fails — an undefined
identifier or a division by zero in a `const` initializer — reports P031 and
keeps the original AST.

```sigma
const[int][BUCKET_COUNT] = 8;
const[int][ENTRY_QW]      = 4;
vec[int][buckets] size[BUCKET_COUNT + 1];      // size = 9
vec[int][entries] size[MAX_ENTRIES * ENTRY_QW + 2]; // size = 130
```

**Tests:** `test_expr_size_vec.sig`, `test_expr_size_neg.sig`,
`test_unary_minus_var.sig`, `test_hash_map.sig` (uses constant expressions
for layout sizes), `test_should_pass_const_fold_bitwise.sig`,
`test_should_fail_const_fold_undefined.sig`, `test_should_fail_const_fold_div_zero.sig`
(P031), `test_should_fail_const_byte_overflow.sig` (S005)

### 16.9 vec[byte] vs vec[int] Stride

`vec[byte]` uses byte stride (index `i` accesses `base + i`), while
`vec[int]` uses qword stride (index `i` accesses `base + i * 8`). This
distinction is enforced at all three scope levels: top-level globals,
store-scoped, and local (stack-allocated).

**Tests:** `test_byte_vec_global.sig` (comprehensive 3-scope test),
`test_byte_vec.sig`

### 16.10 Pointer Model with Escape Analysis

Sigma's pointer system provides `addr[]`, `deref[]`, and `qword[]` with
compile-time escape analysis that prevents dangling pointers to stack
locals (S012–S015).

```sigma
expr[p] = addr[x];           // take address
expr[v] = deref[p];          // read byte through pointer
op set[qword[p]] = 42;       // write qword through pointer
```

**Tests:** `test_ptr.sig`, `test_field_addr_deref.sig`,
`test_qword_write.sig`, `test_qword_deref_chain.sig`,
`test_qword_member_write.sig`

### 16.11 Fat Pointers & Bounds Checking

When `addr[vec]` is taken, the pointer includes both address and length.
Accesses through the pointer are bounds-checked at runtime.

**Tests:** `test_bounds_check_pass.sig`,
`test_bounds_check_fail_read.sig`, `test_bounds_check_fail_write.sig`

### 16.12 Null Pointer Detection

Dereferencing a null pointer (`deref[null]`) or writing through one triggers
a runtime "Null pointer dereference" error.

**Tests:** `test_null_deref_read.sig`, `test_null_deref_const_read.sig`,
`test_null_deref_const_write.sig`, `test_null_deref_write.sig`,
`test_null_deref_vec_read.sig`

### 16.13 argc/argv Support

The `main` function can accept typed parameters:

```sigma
declare func[main(argc[int])] return[void] {
    op io.out[int][argc];    // prints argument count
}
```

**Tests:** `test_argc_basic.sig`, `test_argc_if_one.sig`,
`test_argc_arithmetic.sig`, `test_argc_as_loop_bound.sig`,
`test_argc_pass_to_func.sig`, `test_argc_with_argv.sig`,
`test_argc_argv_ignored.sig`

### 16.14 if/elif/else Chains

Sigma supports full conditional chains with `if`, `elif`, and `else`,
terminated by `;`.

```sigma
if[x > 0] { op io.out[str]["positive"]; }
elif[x == 0] { op io.out[str]["zero"]; }
else { op io.out[str]["negative"]; };
```

**Tests:** `test_if.sig`, `test_if_fizzbuzz.sig`,
`test_if_nested.sig`, `test_if_nested_comprehensive.sig`,
`test_if_deep_nesting.sig`, `test_if_back_to_back.sig`,
`test_if_with_break.sig`, `test_if_classify.sig`,
`test_if_logical_expr.sig`, `test_if_nested_in_loop.sig`,
`test_if_field_direct.sig`

### 16.15 limit Loops (Three-Slot)

General-purpose loops with optional init, condition, and step slots.
Supports for-loop, while-loop, and infinite-loop styles.

```sigma
limit[i = 0][i < 10][i += 1] { body }  // for loop
limit[][x > 0][x -= 1] { body }         // while loop
limit[][][] { body }                     // infinite loop
```

**Tests:** `test_three_slot_limit.sig`, `test_print_loop_stress.sig`,
`test_temp_plus.sig`, `test_temp_chained_plus.sig`

### 16.16 break Statement

Exits the innermost `limit` loop. Only valid inside a loop body (S010 if
used outside).

```sigma
limit[i = 0][i < 10][i += 1] {
    if[i == 5] { break; };
};
```

**Tests:** `test_break.sig`, `test_break_mini.sig`

### 16.17 Predicate Chains & Arms

Pattern-matching-style conditional branching using `pred[type][guard] -> { body }`.
Used for multi-way dispatch with clean syntax.

```sigma
pred[bool][x > 0] -> {
    op io.out[str]["positive"];
};
!pred[bool][x == 0] -> {
    op io.out[str]["zero"];
};
```

**Tests:** `test_pred_decl_union.sig`, `test_pred_inline_union.sig`,
(also used in `linked_list.sig`, `calculator.sig`)

### 16.18 Recursive Functions

Functions can call themselves recursively. A trailing `return` keyword
marks the function as recursive.

```sigma
declare func[factorial(n)] return[int] {
    if[n <= 1] { return[1]; };
    n * factorial[n - 1]
} return;
```

**Tests:** `tests/` include recursive patterns in hash_map and calculator programs.

### 16.19 Variadic I/O

Built-in I/O operations support variadic type/value pairs for mixed output:

```sigma
op io.out[str]["x = "][int][42][str]["\n"];
op io.in[int][x_ptr][byte][b_ptr][bool][flag_ptr];
```

**Tests:** `test_io_out_variadic.sig`, `test_io_out_variadic_eval.sig`,
`test_io_in_all_forms.sig`, `test_io_in_str_two_bracket.sig`,
`test_io_in_two_bracket_byte.sig`, `test_io_in_two_bracket_int.sig`

### 16.20 halt Statement

Immediately terminates execution with exit code 1. Can appear standalone
or inside blocks.

```sigma
op halt[];           // immediate abort
halt;                // standalone form
```

**Tests:** `test_halt.sig`, `test_halt_standalone.sig`,
`test_halt_no_output.sig`, `test_halt_in_limit.sig`,
`test_halt_in_store_op.sig`, `test_halt_in_pred_chain.sig`

### 16.21 Dynamic Heap Allocation (malloc)

First-fit free-list allocator backed by Linux `mmap`, with block splitting
and coalescing. Uses @asm for direct syscall access.

```sigma
eval malloc.init[65536];
expr[p] = malloc.alloc[32];
op set[qword[p]] = 42;
eval malloc.free[p];
```

**Tests:** `test_malloc_heap.sig`, `test_malloc_coalesce.sig`,
`programs/test-programs/malloc_test.sig`

### 16.22 File System Operations

Complete file I/O through syscall wrappers: open, close, fstat, mmap, munmap.
Supports loading entire files into memory via mmap.

```sigma
eval fs.load["/path/to/file"];
expr[sz] = fs[file_size];
expr[ptr] = fs[file_data];
```

**Tests:** `test_filesystem_basic.sig`, `test_fs_open_close.sig`,
`test_fs_load_unload.sig`, `test_fs_read_bytes.sig`,
`test_fs_loop_read.sig`, `test_fs_slice_compare.sig`,
`test_fs_state_fields.sig`, `test_fs_sys_fstat.sig`

### 16.23 Arena Allocator

Bump-allocated memory arena using `vec[int]` as a qword pool. Simple,
fast, no free — just reset the counter. This is an *inline pattern*
(`tests/test_arena_allocator.sig` allocates its own `vec[int]` pool and
uses `pool[0]` as the allocation counter) — there is no `std/arena.sig`
stdlib module; see § 15.3.

```sigma
eval arena.init[];
expr[idx] = arena.alloc[10];
eval arena.write[idx, 42];
```

**Tests:** `test_arena_allocator.sig`

### 16.24 String Operations

String comparison, length, copy, concatenation, tokenization, and
byte-level editing (`strchr`, `strncmp`, `strncopy`, `strsub`, `strins`,
`strdel`) via the `std/string.sig` store. All operations work on raw byte
buffers. `streq` is asymmetric-safe since the `if`/`elif` fix: a byte
mismatch always wins over reaching the end of the first string, so
`streq("", "x") == 0`.

```sigma
eval string.streq[ptr_a, ptr_b];
expr[match] = string[result];   // 1 if equal
```

**Tests:** `test_string_strcat.sig`, `test_string_strcopy.sig`,
`test_string_slen.sig`, `test_string_streq.sig`, `test_strtok.sig`,
`test_string_strchr.sig`, `test_string_strncmp.sig`,
`test_string_strncopy.sig`, `test_string_strsub.sig`,
`test_string_strins.sig`, `test_string_strdel.sig`

### 16.25 Hash Map Data Structure

A complete hash map implementation (in the test suite) using:
- DJB2 hashing for string keys
- Separate chaining for collision resolution
- `vec[int]` for bucket arrays and entry storage
- `vec[byte]` for compact key byte storage
- Insert, get, contains, and update operations

**Tests:** `test_hash_map.sig`, `test_hash_map_empty_key.sig`,
`test_hash_map_long_key.sig`, `test_hash_map_collision.sig`,
`test_hash_map_remove.sig`, `test_hash_map_resize.sig`

### 16.26 Linked List Data Structure

A singly-linked list (in the test suite) built in a `vec[int]` arena pool,
showing manual memory management through array-based allocation and
pointer-like index-based linking with predicate chain traversal.

**Tests:** `programs/test-programs/linked_list.sig`

### 16.27 Brainfuck Interpreter

A complete Brainfuck interpreter written in Sigma, demonstrating:
- 256-byte tape with byte-level access
- 512-byte program buffer from stdin
- Matching bracket scanning (scan_forward / scan_backward)
- Full instruction set: `> < + - . , [ ]`
- Direct sys_read for program input

**Tests:** `programs/bf.sig`

### 16.28 JSON Parser

A JSON parser using `if/elif/else` chain in a `store[json]` with operations
for each token type (skip_ws, open_obj, parse_str, parse_num). Handles
flat JSON objects with string, integer, boolean, and null values.

**Tests:** `programs/test-programs/json_parser.sig`

### 16.29 Interactive Calculator

An interactive arithmetic calculator supporting addition, subtraction,
multiplication, and division. Demonstrates:
- Store-based operation dispatch (`store[arith]`)
- Predicate chains for character classification
- Readline-based interaction loop
- Named field access for parse state

**Tests:** `programs/test-programs/calculator.sig`

### 16.30 Unary Minus

Unary minus is supported in both constant expressions and runtime
expressions with variables:

```sigma
const[int][NEG] = -42;             // compile-time
expr[neg_x] = -x;                  // runtime variable negation
```

**Tests:** `test_unary_minus_var.sig`, `test_expr_size_neg.sig`

### 16.31 Return & Implicit Return

Functions can return values explicitly with `return[expr]` or implicitly
via a trailing expression without semicolon.

```sigma
declare func[add(a, b)] return[int] {
    return[a + b];                 // explicit
};
declare func[double(x)] return[int] {
    x * 2                          // implicit
};
```

**Tests:** `test_return.sig`, `test_return_expr.sig`,
`test_return_ident.sig`, `test_implicit_return.sig`

### 16.32 Semantic Analysis & Error Detection

The compiler's semantic pass detects and reports:
- Type mismatches (S004–S007)
- Immutable mutation (S009)
- Break outside loop (S010)
- Store field type mismatch (S011)
- Pointer escape (S012–S015)
- Empty match statement (S016)
- Typed expr bind type mismatch (S037, e.g. function signatures)
- Cannot call a non-function field (S038, e.g. p.x[args] where x is int,
  or a union with no func/vec branch like p.inner.u[args] where u is int|str)
- Duplicate functions (C023) and namespaces (D024)
- Private field access (C036)
- Division by zero (C031)
- Variadic I/O errors (C032–C035)

**Tests:** `test_should_fail_*.sig` suite (160 negative tests)

### 16.33 Function Pointers

`func[<params>] return[<ret>]` is a type constructor, `addr[func]` produces
function pointers, and `fp[args]` / `eval fp[args]` call them indirectly
with full argument checking (S007/S008) and runtime null checks. Typed binds
verify signatures (S037); `func[..] | null` unions make them nullable. See
§ 5.3, § 8.6, and § 12.6.

```sigma
mut expr[func[int, int] return[int]][fp] = addr[add];
expr[r] = fp[10, 5];                // indirect call -> 15
op set[fp] = addr[sub];

// Func-typed store fields: store[field][args] calls directly.
store[registry] { func[int, int] return[int] [handler]; }
op set[registry[handler]] = addr[add];
expr[r2] = registry[handler][20, 22];   // 42
```

Codegen errors mid-emission unlink the partially-written `output.s`, so a
failed compile can never leave a truncated assembly file behind.

**Tests:** `test_func_ptr_basic.sig`, `test_func_ptr_higher_order.sig`,
`test_func_ptr_nullable_union.sig`, `test_func_ptr_null_call.sig`,
`test_should_fail_func_ptr_*.sig`, `test_store_func_field.sig`,
`test_store_func_field_null.sig`, `test_should_fail_func_ptr_field_*.sig`,
`test_func_ptr_copy.sig`, `test_func_ptr_scoped.sig`, `test_func_const.sig`,
`test_func_const_null.sig`, `test_body_const.sig`

### 16.34 `match` Statement

Value dispatch over a list of multi-value arms, a `[]` catch-all default,
inclusive `[min..max]` range patterns, and optional `if [cond]` guards. Dense
integer matches are lowered to a jump table (§ 9.5).

```sigma
expr[k] = term[key];
match[k] {
    [17, 18]  { eval ed.save[]; };          // Ctrl+Q / Ctrl+S
    [1000]    { eval ed.move_up[]; };       // arrow key (up)
    [32..45]  { eval ed.insert_char[k]; };  // printable ASCII
    []        { /* default: ignore */ };
};
```

**Tests:** `test_match_basic.sig`, `test_match_edge_cases.sig`,
`test_match_guards.sig`, `test_match_local_vars.sig`, `test_match_nested.sig`,
`test_match_jump_table.sig`, `test_match_range_patterns.sig`,
`test_warn_match_duplicate_case.sig` (W003),
`test_should_fail_match_type_mismatch.sig`,
`test_should_fail_match_default_not_last.sig`,
`test_should_fail_match_duplicate_default.sig`,
`test_should_fail_match_empty.sig` (S016). See § 9.5 for the full syntax.

### 16.35 Bitwise Operators

C-style bitwise operators on 64-bit signed integers (see § 4.4):

```sigma
flags = 0x0F;
expr[clear] = flags & ~0x01;    // bitwise AND + one's complement
if[(flags >> 1) & 1 == 1] { ... };   // test bit 1

expr[pow2] = 1 << n;             // shifts left (count masked mod 64)
expr[shrank] = -64 >> 3;         // arithmetic shift right -> -8
```

- `&`, `|`, `^` lower directly to `and`/`or`/`xor` on the value stack;
  `<<`/`>>` to `shl`/`sar` (shift count from the right operand).
- `~` is a prefix unary operator lowering to `not`.
- Both operands of a bitwise/shift op must type-check as `int` (S004).
- Const expressions fold at parse time, so `vec` sizes may use them
  (e.g. `size[1 << 8]`).

Compound update operators (`&=`, `|=`, `^=`, `<<=`, `>>=`) are supported in
limit loop step slots and in `op set[...]` mutation targets (see § 13.5) —
including vec-element targets — lowering to `and`/`or`/`xor`/`shl`/`sar` on
the target memory slot. Both the target and the value of a bitwise compound
update must be `int` (S004); `op set` `+=`/`-=` targets are held to the same
rule. `op set[flags] |= 1`-style updates are the idiomatic way to manipulate
state bitfields — the editor example uses them for its dirty/done flags.

**Tests:** `test_bitwise_ops.sig`, `test_bitwise_shifts.sig`,
`test_compound_bitwise.sig` (pass),
`test_should_pass_op_set_compound_bitwise.sig`,
`test_should_pass_op_set_compound_vec_int.sig`,
`test_should_pass_member_compound_ops.sig`,
`test_should_pass_member_compound_byte_field.sig`,
`test_should_pass_store_op_compound_vec_int.sig` (pass),
`test_should_fail_bitwise_str.sig`, `test_should_fail_bitwise_not_str.sig`
(S004), `test_should_fail_compound_str_target.sig`,
`test_should_fail_compound_str_value.sig`,
`test_should_fail_op_set_compound_str_target.sig`,
`test_should_fail_op_set_compound_str_plusminus.sig` (S004 — compound update
target/value not int), `test_should_fail_compound_in_expr.sig` (P001).

### 16.36 Global Scalars (Top-Level `expr`)

Top-level `expr[x] = v` declares a mutable global scalar (see § 6.5): a BSS slot
emitted by the codegen BSS pass, registered as a mutable symbol (so writes are
allowed), and initialized at runtime from the start of `main` in declaration order.
Initializers may reference earlier globals or string literals (literal `const`s
only — non-literal `const` values are not runtime-initialized, a pre-existing
limitation). Global compound update operators in `limit` step slots (`g &= g - 1`)
exercise the global compound-assign codegen path.

**Tests:** `test_global_scalar.sig` (literals, expression + string initializers,
global `&=`/`<<=` in step slots),
`test_should_fail_global_init_undefined.sig` (C020 — initializer references an
undeclared variable).

---

## 17. Module System & Namespaces

### 17.1 A File Is a Module

Every `.sig` file is a **module** — a namespaced compilation unit that may
contain any top-level Sigma declaration: `func`, `const`, `store`, and
(inside stores) `op`s and fields. There is no special "library" file kind:
a user module and a stdlib module are compiled through the exact same path,
and a module can use every Sigma feature — including importing other modules.

```sigma
// math.sig — a module                                    // main.sig
const[int][PI] = 314;                                    // use[math];
declare func[abs(x)] return[int] { ... }                 // ...
store[mathbox] { ... }
```

Importing `math.sig` with `use[math]` makes its declarations reachable under
the qualified namespace `math` (see §17.4).

### 17.2 `use[...]` — Import Syntax

```sigma
use[path];                // import by path (max 3 components)
use[path as alias];       // also bind the module under `alias`
```

- The path's last component becomes the module's namespace name
  (`use[std.io]` → namespace `io`).
- Paths support up to **2 components** (`use[std.io]`, `use[sub.deep]`);
  deeper paths are rejected with `error[D001]` (see §17.8).
- `use[... as x]` binds the module under both its real name and the alias —
  see §6.1 for full alias semantics and the D024 collision rules.

### 17.3 Resolution Order

A `use[path]` clause resolves to a file by trying, in order:

0. `<root>/<path>.sig` — the SIGMA.toml project root, **when a SIGMA.toml
   defines one** (see §17.9)
1. `<importer_dir><path>.sig` — next to the *importing* file
   (`main.sig` in `src/` imports `src/math.sig`)
2. `<path>.sig` — relative to the working directory
3. `std/<path>.sig` — the standard library

The first candidate that opens wins. `use[std.io]` therefore finds
`std/io.sig`; `use[math]` finds `tests/math.sig` when the importing file
lives in `tests/` (step 1), or `std/math.sig` when one exists (step 3).
With a SIGMA.toml root, the same `use[std.io]` resolves
`<root>/std/io.sig` first — std is just a directory under the project
root, with no special treatment.

### 17.4 Qualified Access

Imported module declarations are reached by qualified names:

```sigma
use[std.io];
use[math];

declare func[main] {
    expr[r1] = math.abs[-5];        // module func call (emits call math_abs)
    eval io.out[int][r1];

    expr[p] = math.PI;              // module const read (var_math_PI)
    eval io.out[int][p];

    expr[v] = math.mathbox.init[5]; // module store op chain
    expr[t] = math.mathbox.total[]; //   (call mathbox_op)
    eval io.out[int][t];
}
```

- **Module funcs** (`math.abs[...]`) are called through mangled labels
  (`math_abs:`); a module func may call sibling module funcs by plain name
  inside its own body.
- **Module consts** (`math.PI`) compile to mangled BSS/rodata slots
  (`var_math_PI`).
- **Module stores** keep their *global* store name, so their ops are callable
  via the qualified chain `math.mathbox.op[args]` from the importing file.
- Module declarations are excluded from the main file's func table — module
  names cannot shadow main-file funcs or trigger the no-funcs/dup-func
  checks.

### 17.5 Nested Imports

A module may itself import other modules. `use[...]` clauses inside a
module's body are spliced recursively, resolved relative to the *module's*
own directory (candidate 1 in §17.3 uses the module's dir, not the main
file's):

```
main.sig ──use[sub.deep]──> tests/sub/deep.sig
                                 └──use[helper]──> tests/sub/helper.sig
```

Nested imports are depth-first, and each module's declarations stay
namespaced to *their* module via marker tokens — a module's decls never leak
into the importing file's scope.

### 17.6 Dedup & Cycles

Each module is spliced exactly once per compilation, keyed on its namespace
name:

- `use[std.io]` appearing in two different files splices `std/io.sig` once;
  both files still bind the name `io` locally (D024 is per module scope —
  see §17.8).
- A module that (transitively) imports itself is skipped on re-entry —
  import cycles terminate via the dedup registry rather than recursing
  forever.

### 17.7 Missing Modules

When a `use[path]` resolves to no file, the compiler reports a dedicated
error listing every search path it tried:

```
error[D039]: Module not found: ghost (tried: tests/ghost.sig, ghost.sig, std/ghost.sig)
```

The candidates are the same search paths from §17.3 — the SIGMA.toml
root prefix `<root>/<path>.sig` when a root is configured, then
`<importer_dir><path>.sig`, `<path>.sig`, and `std/<path>.sig`. D039
fires at *import* time (in the module splicer), so a genuinely missing
module can never degrade into a confusing downstream `error[C028]` at
member access.

The **same-file forward declaration** behavior is preserved: if the
importing file declares a store with the same name as the path's last
component (`use[fwd]` + `store[fwd]` in one file), the clause is treated as
that store's forward namespace declaration — the historical same-file
semantics — and no module file is sought at all, so D039 never fires. See
tests/test_should_pass_module_forward_decl.sig.

D039 is reported by the module splicer **before** any file open, but the
use clause itself is validated first: a path deeper than 2 components is
`error[D001]` and a duplicate namespace is `error[D024]` — both checked at
scan time so D039 never masks a real spec violation, even when the
(duplicate / too-deep) import's module file is missing.

### 17.7.1 Source Identity in Diagnostics

Every token in the combined stream remembers which file it came from. Each
spliced module registers its source buffer (and resolved path) with the
error reporter; the `TT_MODULE` markers that bound its tokens carry the
source id, and the parser switches the active source as it consumes them.
So when a parse error lands inside an imported module, the location line
and snippet come from **that module's file** — ` --> <module path>:L:C`
with the module's own line text — not the importing file's source. The
main file is source id 0; module ids start at 1. This also fixes the
EOF/unclosed-delimiter context (P002/P003) inside modules.


### 17.8 Namespace Depth & Duplicate Detection

- Namespace (path) depth is limited to 3 components (`use[a.b.c]` is valid;
  `use[a.b.c.d]` is `error[D001]`). Path components map to nested
  directories: `use[a.b.c]` resolves to `a/b/c.sig`. The depth check runs
  both in the module splicer (before
  any file lookup) and in the parser.
- **The namespace is the last path component.** `use[aa.bb.cc]` registers
  the namespace `cc`, so two deep paths that share a leaf name collide as
  D024 (e.g. `use[aa.bb.cc]` and `use[xx.yy.cc]` both bind `cc`). Use an
  alias (`use[aa.bb.cc as mycc]`) to keep both.
- **D024 is scoped per module.** Two `use` declarations collide only when they
  appear in the *same file* (same module scope): duplicates where at least
  one import is unaliased, or the same alias bound twice. The same stdlib
  imported by two different files coexists — each file binds the name in its
  own module scope. See §6.1 and §26.5 for the full D024 rules.
- Namespaces are otherwise implicitly declared by `use` and store
declarations; a store named `io` creates a namespace `io`.

### 17.9 `SIGMA.toml` — Project Root Configuration

`sigc` optionally accepts a `SIGMA.toml` file that anchors `use[...]`
resolution to a **project root**, making builds independent of the working
directory. Discovery walks **up** from the current directory (like Cargo):
the first `SIGMA.toml` in CWD, `..`, `../..`, … wins.

```toml
# SIGMA.toml
[sigma]
root = "src"     # every use[a.b] resolves as <root>/a/b.sig
```

- The `root` value is resolved against the directory that *contains*
  `SIGMA.toml` — so `sigc` can be invoked from any subdirectory of the
  project. `root = "."` (the default when the key is absent) means the
  toml's own directory.
- With a root configured, resolution order becomes
  `<root>/<path>.sig` → `<importer_dir><path>.sig` → `<path>.sig` →
  `std/<path>.sig` (§17.3). The root-absolute candidate comes first, and
  `std/` under the root (e.g. `use[std.io]` → `<root>/std/io.sig`)
  shadows the compiler's stdlib directory.
- The reader is a minimal TOML subset implemented in C (`sigc/toml.c`, no
  libc): `#` comments, `[table]` headers, and `key = value` pairs with
  quoted or bare string values. Only the `[sigma]` table is read; other
  tables and keys are ignored.
- Without a `SIGMA.toml`, behavior is unchanged: the importer-dir → CWD →
  std/ order from §17.3 applies, and D039's search-path list shows those
  candidates. With one, the D039 list leads with the root-relative path.

### 17.10 Namespace Resolution in Codegen

The codegen builds a `declared_ns_pointers` table during the first pass.
During code emission, when it encounters `op namespace.op[...]`, it:
1. Looks up the namespace in the declared namespaces table
2. Looks up the op name in the store's dispatch table
3. Generates a `call` to the store-prefixed label `var_<store>_<op>`

### 17.11 Module Member Privacy

Top-level module declarations can be marked `private` — visible only inside
their own module (reachable by plain name from sibling funcs/consts), never
through qualified access from an importing file:

```sigma
// mpriv.sig
const[int][PUB] = 314;

private const[int][SECRET] = 99;

private declare func[hidden(x)] return[int] { return x * 2; }

declare func[shown(x)] return[int] {
    expr[y] = hidden[x];      // plain-name call to a private func — OK
    return y + SECRET;        // plain-name read of a private const — OK
}
```

- `private` prefixes `const`, `expr`, `vec`, `pred`, and `declare func` at the
top level of a module file. Members are **public by default** (existing
modules keep working unchanged).
- Qualified access from an importing file (`mpriv.SECRET`, `mpriv.hidden[...]`)
is rejected with `error[C040]: Module member is not public`.
- Privacy is per-declaration: `private` on one member does not affect the
others.
- Store declarations in modules are not affected — stores keep their global
name across the whole program.

### 17.12 Re-exports (`export use` / `public use`)

`export use[path];` inside a module re-exports the imported module's
**public** members under the re-exporting module's namespace (Rust-style
`pub use`), flattening deeper trees to one level. `export` is the
first-class keyword (identical to `public` before any top-level decl or
use clause); `public use[path]` remains valid as the explicit counterpart
of `private`. Importers of the re-exporting module can reach the
re-exported members qualified:

```sigma
// rexp_a.sig
const[int][H] = 21;
declare func[double(x)] return[int] { return x * 2; }
private const[int][Z] = 7;      // never re-exported

// rexp_b.sig
export use[rexp_a];             // rexp_a's PUBLIC members join rexp_b's
const[int][B] = 5;
declare func[triple(x)] return[int] { return x * 3; }
// (`public use[rexp_a]` is an equivalent spelling)

// main.sig
use[rexp_b];
expr[r] = rexp_b.double[6];     // → rexp_a.double (re-exported func)
expr[h] = rexp_b.H;             // → rexp_a.H     (re-exported const)
expr[t] = rexp_b.triple[3];     // own member
```

- Re-exported members keep their **owning module's** mangled labels
  (`rexp_b.double` emits `call rexp_a_double`).
- Only **public** members re-export; `private` members of the target module
  are invisible through the re-export (referencing them fails like any
  missing member).
- Re-exports are **transitive**: if rexp_a itself `public use`s another
  module, its public members come along (chain depth is capped, so re-export
  cycles terminate).
- A module's own members take precedence over re-exported names (own decls
  are matched first).
- `export`/`public use` in the main file has no effect — re-exports only
  matter inside modules (the module context comes from the TT_MODULE
  marker the splicer emits for imported files).
- `export` is a **module-level** keyword: before a `use` clause it means
  re-export, before a decl it is a no-op (module members are public by
  default). Store fields keep using `public`/`private` inside the store
  body.

---

## 18. Predicates & Base Clauses

### 18.1 Predicate Declaration

```sigma
declare pred[bool][even(n)] = n % 2 == 0;
```

Predicates are named boolean expressions with parameters.

### 18.2 Predicate Arms

In operation bodies, predicate arms provide conditional branching:

```sigma
pred[bool][ca != cb] -> {
    op set[result] = 0;
    expr[done] = 1;
};
pred[bool][ca == 0] -> {
    op set[result] = 1;
    expr[done] = 1;
};
```

### 18.3 Base Clause

```sigma
base[x -> 0] {
    expr[result] = 1;
}
```

The base clause is a recursion terminator. `x -> 0` means "when x converges to 0".
It is used alongside recursive function calls for structural recursion.

---

## 19. Assembly Embedding

### 19.1 `@asm` Blocks

Raw x86-64 NASM assembly can be embedded inline:

```sigma
declare op[sys_write(fd, buf, len)] = @asm {
    mov rax, 1          // SYS_write
    syscall
};
```

The `@asm` block body is the raw text between `@asm {` and `}`. The lexer
captures the text pointer and length directly from the source.

### 19.2 Store-Prefixed Variable Access

Inside store-bound ops, variables and parameters are mangled with the store
name prefix. The `@asm` body can reference these:

```sigma
store[io] {
    field[bytes_read];
    
    declare op[sys_read(fd, buf, len)] = @asm {
        mov rax, 0
        syscall
        mov [var_io_bytes_read], rax    // Store-prefixed BSS access
        ret
    };
}
```

In assembly mode, parameters are read from the store-prefixed BSS variables
(e.g., `var_io_fd`, `var_io_buf`, `var_io_len`) rather than from registers.

---

## 20. Semantic Analysis

### 20.1 Semantic Pass Overview

The semantic pass (`sigma/semantic.s`) runs between parsing and codegen. It
walks the AST and enforces:

- Type checking (binary expressions, const bindings, return types, call args)
- Mutability enforcement (cannot write to const/expr bindings)
- Break scope validation
- Store field type validation
- Pointer escape analysis (addr-of-local checks)
- Function signature registration and call-site validation
- Union type compatibility checking

### 20.2 Type System Internals

Types are represented as structs in a dedicated type pool. The common
layout is 24 bytes; `KIND_FUNC` nodes are 32 bytes:

```
+0: qword kind     (KIND_PRIMITIVE=0, KIND_UNION=1, KIND_VEC=2, KIND_STORE=3, KIND_NULL=4, KIND_FUNC=5)
+8: qword base     (name_ptr for primitives; left type for unions; elem type for vecs; return type for funcs)
+16: qword sub     (0 for primitives; right type for unions; size for vecs; params array ptr for funcs)
+24: qword —        (0 for the 24-byte kinds; params_count for funcs)
```

Primitive types are pre-allocated during `sem_type_init()`:
`any`, `int`, `str`, `bool`, `byte`, `float`, `void`, `null`

### 20.3 Type Checking Rules

- **Binary expressions**: Both operands must be compatible types. Comparisons
  return `bool`. Arithmetic returns the left operand's type.
- **Const bindings**: Declared type must match initializer type (or both `any`).
- **Return types**: Expression type must match declared return type (or both `any`).
- **Call arguments**: Argument types must match parameter types (when annotated).
- **Store fields**: Assigned value type must match declared field type.

### 20.4 Mutability Rules

- `const` bindings are immutable
- `expr` bindings are immutable
- `var` store fields are mutable (default for untyped)
- `mut int[name]` store fields are mutable
- Bare `int[name]` store fields are immutable
- Limit loop variables are mutable

Writing to an immutable binding causes error S009.

### 20.5 Symbol Table

The semantic pass maintains a symbol table (`sem_sym_table`) with 24-byte records:

```
+0: qword name_ptr     (pointer to identifier string)
+8: qword type_ptr     (pointer to type graph node)
+16: qword is_mutable  (0 or 1)
```

Symbols are looked up most-recent-first (inner scopes shadow outer). The table
holds up to 400 entries.

### 20.6 Store Op Body Checking

The semantic pass walks every `declare op[...]` body inside a store and
type-checks it store-field-aware — parity with the checks main performs on
`store[field]` writes:

- **Target resolution** (`sem_op_set_target_type`): an `op set[name]` target
  that matches a store field resolves to the field's declared type (ANY for
  bare `var`/`field`); a bracket member `lst[i]` resolves to the vec element
  type; deref / dot / unknown targets stay permissive (ANY).
- **Plain assignments** (`op set[field] = value`): a value whose type
  conflicts with the field's declared type reports S011. A `byte` field
  accepts `int` values (codegen truncates) — the same numeric latitude the
  compound rule gives byte targets.
- **Dot-form func-field writes**: `op set[p.cb] = addr[fn]` — and the nested
  forms `op set[p.inner.cb] = addr[fn]` / `op set[p.mid.leaf.cb] = addr[fn]`
  at any chain depth — resolve the store field type through the instance
  chain (`sem_dot_write_field_type`, which names the func field's store by
  the outermost node's base — correct at every depth) and get S011
  signature parity with the bracket form: rebinding a `func[...]` field (or
  a `func[...] | null` union) with a wrong-signature function pointer is
  rejected, while same-signature rebinds compile and dispatch the new
  handler at runtime. Non-func dot-form writes keep their permissive
  behavior. The diagnostic names the resolved store and field
  (`'inner.cb'`, `'leaf.cb'`), not just the chain base.
- **Compound updates**: bitwise compounds (`&=`, `|=`, `^=`, `<<=`, `>>=`)
  and `+=`/`-=` require an `int`-typed target; a `str` field or `vec[str]`
  element target is rejected (S004), matching the limit-step rule.
- **Read-side resolution** (`expr[x] = lst[i]`): member reads resolve store
  vec element types and the bound local is registered with its inferred
  type, so mismatched reads flow into the checks above — `expr[x] = names[0]`
  on a `vec[str]` followed by `op set[nums[0]] = x` reports S011, and
  `names[0] & 1` on a `vec[str]` reports S004.
- **Op parameters**: `declare op[foo(p, q)]` params are registered as symbols
  for the duration of the op body (typed if annotated, else ANY), correctly
  shadowing same-named globals; the symbol table is snapshot/restored per op
  body so nothing leaks between ops or into later passes.
- **Nested bodies**: the checks apply recursively inside `if`/`match`/`limit`
  bodies within the op.

**Tests:** failures `test_should_fail_store_op_compound_str_vec.sig`,
`test_should_fail_store_op_compound_str_field.sig`,
`test_should_fail_store_op_compound_nested.sig`,
`test_should_fail_store_op_compound_str_plus.sig` (S004),
`test_should_fail_store_op_plain_vec_int.sig`,
`test_should_fail_store_op_plain_str_field.sig`,
`test_should_fail_store_op_plain_field_to_field.sig` (S011),
`test_should_fail_store_op_read_str_to_int.sig` (S011),
`test_should_fail_store_op_read_str_bitwise.sig` (S004); passes
`test_should_pass_store_op_compound_vec_int.sig`,
`test_should_pass_store_op_read_vec_int.sig`.

Op-parameter forms of the nested func-field rules (call-through and
write-through `p.inner.cb[args]` / `op set[p.inner.cb] = addr[fn]` inside
`declare op[callp(p[reg])]` bodies) are covered by
`test_store_op_inst_param.sig`, `test_store_op_nested_inst_param.sig`,
`test_store_op_nested_inst_param_rebind.sig` (pass) and the failures
`test_should_fail_store_op_inst_param_arity.sig`,
`test_should_fail_store_op_inst_param_type.sig`,
`test_should_fail_store_op_nested_inst_param_arity.sig`,
`test_should_fail_store_op_nested_inst_param_type.sig`,
`test_should_fail_store_op_nested_inst_param_dot_rebind_sig.sig` (S011),
`test_should_fail_store_op_nested_inst_param_not_callable.sig` (S038).

---

## 21. Compiler Architecture

### 21.1 Compiler Pipeline

```
Source (.sig)
    │
    ▼
[1. Lexer] (sigma/lexer.s)
    │  Token stream (24-byte Token structs)
    ▼
[1b. module splicer] (in sigma/main.s)
    │  Detects use[...], resolves module files, lexes + splices recursively
    │  (nested imports: <importer_dir>/x.sig, x.sig, std/x.sig)
    ▼
[2. Parser] (sigma/parser.s)
    │  AST (arena-allocated node pool)
    ▼
[3. Semantic Analyzer] (sigma/semantic.s)
    │  Type-checked AST
    ▼
[4. Code Generator] (sigma/codegen.s)
    │  x86-64 NASM assembly
    ▼
[5. NASM Assembler]
    │  ELF64 object file
    ▼
[6. Linker (ld)]
    │  Executable binary
    ▼
[7. Runtime (qemu-x86_64)]
```

### 21.2 Compiler Files

| File               | Purpose                                    |
|--------------------|--------------------------------------------|
| `sigma/main.s`     | Entry point (`_start`), file I/O, pipeline orchestration, recursive module splicing (`use[...]` resolution + nested imports) |
| `sigma/lexer.s`    | Lexer: tokenizes source into 24-byte tokens|
| `sigma/parser.s`   | Recursive descent parser, builds AST        |
| `sigma/ast.s`      | AST node type definitions and layouts       |
| `sigma/semantic.s` | Semantic analysis pass (type checking, mutability, escape analysis) |
| `sigma/codegen.s`  | Code generator (NASM x86-64 emission)       |
| `sigc/zork_error_handlers.c` | Consolidated Zork Protocol diagnostics (parse, EOF-context, semantic, codegen, driver, warnings) |
| `sigc/zork_error_handlers.h` | Zork phase/kind enums (single source of truth)             |
| `sigc/zork_helpers.h` | Shared C helpers (syscalls, string)    |

### 21.3 AST Node Types

The AST is arena-allocated from a 10 MB memory pool (`ast_memory_pool`). Each
node has a 4-byte type tag and 4 bytes of flags, followed by type-specific fields:

| Node Type           | Constant | Size  | Purpose                        |
|---------------------|----------|-------|--------------------------------|
| AST_PROGRAM         | 1        | 32    | Root node                      |
| AST_USE_DECL        | 2        | 40    | Module import                  |
| AST_STORE_DECL      | 3        | 40    | Store declaration              |
| AST_FUNC_DECL       | 4        | 72    | Function declaration           |
| AST_OP_DECL         | 5        | 56    | Operator declaration           |
| AST_EXPR_BIND       | 6        | 32    | Expression binding             |
| AST_OP_STMT         | 7        | 48    | Operator statement             |
| AST_EVAL_STMT       | 8        | 48    | Eval statement                 |
| AST_LIMIT_STMT      | 9        | 56    | Loop statement                 |
| AST_BASE_STMT       | 10       | 48    | Base case                      |
| AST_PRED_ARM        | 11       | 40    | Predicate arm                  |
| AST_CONST_BIND      | 12       | 40    | Constant binding               |
| AST_PRED_DECL       | 13       | 56    | Predicate declaration          |
| AST_BINARY_EXPR     | 20       | 24    | Binary expression              |
| AST_UNARY_EXPR      | 21       | 24    | Unary expression               |
| AST_INT_LIT         | 22       | 24    | Integer literal                |
| AST_STRING_LIT      | 23       | 24    | String literal                 |
| AST_BOOL_LIT        | 24       | 24    | Boolean literal                |
| AST_IDENTIFIER      | 25       | 24    | Identifier                     |
| AST_MEMBER_ACCESS   | 26       | 32    | Field/index access             |
| AST_ASM_BLOCK       | 27       | 32    | Assembly block                 |
| AST_FIELD_DECL      | 30       | 32    | Store field declaration        |
| AST_TYPE_EXPR       | 31       | 24    | Type expression                |
| AST_PARAM           | 32       | 32    | Function/op parameter          |
| AST_ADDR_EXPR       | 33       | 24    | Address-of expression          |
| AST_DEREF_EXPR      | 34       | 24    | Dereference expression         |
| AST_VEC_DECL        | 35       | 40    | Vector declaration             |
| AST_OP_SET_STMT     | 36       | 32    | Set statement                  |
| AST_ASSIGN_EXPR     | 37       | 32    | Assignment expression          |
| AST_RETURN_STMT     | 38       | 24    | Return statement               |
| AST_IMPLICIT_RETURN | 39       | 24    | Implicit return                |
| AST_UNION_TYPE      | 40       | 32    | Union type                     |
| AST_NULL_LIT        | 41       | 24    | Null literal                   |
| AST_STORE_INSTANCE  | 42       | 32    | Store instantiation            |
| AST_BREAK_STMT      | 43       | 16    | Break statement                |
| AST_IF_STMT         | 44       | 48    | If statement                   |
| AST_MATCH_STMT      | 45       | 56    | Match statement (discriminant + case array + default) |
| AST_MATCH_CASE      | 46       | 48    | Match case (`[v1, v2] { body }` + guard) |
| AST_RANGE_EXPR      | 47       | 24    | Range pattern (`min..max`)     |
| AST_FUNC_TYPE       | 48       | 32    | Function signature type (`func[..] return[..]`, type constructor) |

### 21.4 Token Structure

Each token is 24 bytes:

```
+0:  int32 type       (token type ID)
+4:  int32 line       (source line, 1-indexed)
+8:  int32 col        (source column, 1-indexed)
+12: int32 len        (token byte length in source)
+16: int64 val        (pointer to source text for identifiers/strings;
                       integer value for numeric literals)
```

---

## 22. The Zork Error Protocol

### 22.1 Overview

Zork is the Sigma compiler's diagnostic system. A single consolidated C module
(`sigc/zork_error_handlers.c`) renders every compiler diagnostic — parse,
semantic, codegen, driver/splicer, and warnings — as rich, structured output:
phase banners, source snippets, caret pointers, phase-namespaced error codes,
and narrative explanations. It replaces the three legacy C modules (`zork.c`,
`zork_context.c`, `zork_semantic.c`) with an identical exported symbol set, so
the assembly link is unchanged. Shared syscall/string helpers live in
`sigc/zork_helpers.h` (static inline); the error-kind enumerators live in
`sigc/zork_error_handlers.h` (single source of truth), and
`tools/gen_zork_ids.py` derives the NASM `equ` block (`sigc/zork_ids.inc`)
from them at build time.

Every diagnostic flows through the single entry point
`zork_emit(zork_phase, kind, ctx)`:

- `ZK_PHASE_PARSE` — parser (token-driven, reads `g_curr_token_ptr` and the
  parser's "expected …" enum)
- `ZK_PHASE_SEM` — semantic analyzer
- `ZK_PHASE_CODEGEN` — code generator
- `ZK_PHASE_LEXER` — lexer (token/string-buffer overflow and the lexer's own
  detection: unterminated string/comment, invalid character, bad escape)
- `ZK_PHASE_DRIVER` — main.s (module splicer, file I/O)
- `ZK_PHASE_WARN` — compile-time warnings (does not abort compilation)

### 22.2 Error Format

Every diagnostic renders a `[Zork][<Phase>]` banner, a ` --> <file>:<line>:<col>`
location line with a source snippet + caret when the error carries a position,
a `  = <detail>` line, and a `[Zork]` narrative. For example:

```
[Zork][Semantic] error[S009]: Cannot mutate an immutable binding
 --> tests/example.sig:4:8
  |
 4|      op set[y] = 3;
     |       ^
  = Cannot mutate an immutable binding: y

  [Zork] Only 'mut' variables can be reassigned. Constants and function
  [Zork] parameters are immutable by default in Sigma.
```

Phase banners are `[Zork][Parse]`, `[Zork][Semantic]`, `[Zork][Codegen]`,
`[Zork][Lexer]`, `[Zork][Driver]`, and `[Zork][Warning]`.

### 22.3 Error Reporting Flow

1. Assembly code detects an error condition
2. Sets global variables with error context (`g_zork_line`/`g_zork_col`,
   `g_zork_name1`/`g_zork_name2`, `g_zork_type1`/`g_zork_type2`,
   `g_zork_count1`/`g_zork_count2`, and the F.6 AST-context globals
   `g_zork_node`/`g_zork_scope`)
3. Calls `zork_emit(ZK_PHASE_*, kind, NULL)` (x86-64 C calling convention)
4. The C reporter resolves the active source, prints the banner, location,
   snippet, caret, detail line, and narrative, then flushes to stderr
5. Assembly checks the error flag and aborts the phase

### 22.4 Source Identity & Node Attribution

- **Parse** diagnostics are token-driven: the location comes from the current
  token, and every token remembers the source id of the file it came from
  (main = 0, spliced modules ≥ 1), so parse errors inside imported modules
  render the module's path + snippet.
- **Semantic** diagnostics carry the statement/expression position where the
  AST node has a parser-threaded position (op-set/assign nodes at +32/+36,
  match statements at +56/+60) and the type-graph pointers used by the rich
  type-mismatch messages.
- **Codegen** diagnostics use per-decl source switching (`use_decl_src`); at
  decl-level and member-access sites that lack a position, the site threads
  the offending AST node via `g_zork_node`, and the reporter resolves the
  node's source with the parse-epoch map (`zork_source_of_node`). Kinds whose
  nodes carry no position render a **path-only** ` --> <file>` line.
- **Driver** diagnostics (splicer, file I/O, lexer overflow, source-registry
  exhaustion) come from main.s.

The full code tables are in §26.

---

## 23. sigilc — The sigIL Compiler in Sigma

> The Python prototype interpreter (`prototype/`) was **deleted** on 2026-08-01.
> It was superseded by the real bootstrap effort: the first compiler written
> in Sigma itself.

### 23.1 Overview

`sigilc` is a sigIL compiler written entirely in Sigma (`bootstrap/sigil/`).
It is the concrete start of the self-hosting path (§ 1.4): a compiler whose
source is a `.sig` program, compiled by the assembly `sigc`. The Makefile
builds it by concatenating the canonical cores (reusable stores with no
`use[]`/`main`) followed by the entrypoint, then running `sigc`:

```bash
cat lexer.sig parser.sig semantic.sig arm64/{all,targ,abi,isel,emit}.sig \
    main.sig > build/sigilc.driver.sig
qemu-x86_64 ./build/sigc build/sigilc.driver.sig
# ... assemble build/output.s and link to build/sigilc
```

Pipeline: `Parser.parse_file` (lexer + parser) → `Semantic.check` (SSA
verifier) → `Arm64Emit.emit_all`. Assembly is written to stdout so
`sigilc x.sigil > x.s` works; usage errors go to stderr. Exit status is 0 on
success and 1 on usage/parse/semantic failure (via `op halt[]`).

### 23.2 Components

| File                        | Purpose                                      |
|-----------------------------|----------------------------------------------|
| `bootstrap/sigil/main.sig`  | Entrypoint: argv handling, pipeline driver   |
| `bootstrap/sigil/lexer.sig` | sigIL lexer (tokens, comments, literals)     |
| `bootstrap/sigil/parser.sig`| sigIL recursive-descent parser → AST         |
| `bootstrap/sigil/semantic.sig` | SSA semantic verifier (see § 23.4)        |
| `bootstrap/sigil/SPEC.md`   | The sigIL language specification             |
| `bootstrap/sigil/arm64/all.sig`    | Backend aggregator store               |
| `bootstrap/sigil/arm64/targ.sig`   | Target description (rsave/rclob tables)|
| `bootstrap/sigil/arm64/abi.sig`    | Calling convention helpers             |
| `bootstrap/sigil/arm64/isel.sig`   | Instruction selection + linear-scan register allocator (mirrors QBE isel.c) |
| `bootstrap/sigil/arm64/emit.sig`   | Assembly emission (mirrors QBE emit.c)    |

### 23.3 AArch64 Backend Status

The backend mirrors QBE's architecture (`targ.c` / `abi.c` / `isel.c` / `emit.c`):

- **Done**: module header + `_start`, prologue/body/ret emission, straight-line
  integer lowering (`add` and friends), comparisons, constant materialization
  (`mov`/`movk`), control flow (block labels, `jmp`, `jnz`), calls (parameter
  spilling, scalar arg moves into `x0`–`x7`, `bl`, ret-value reload), phi
  parallel-copy emission on CFG edges, linear-scan register allocation, and
  load/store/alloca lowering.
- **Register allocation**: `Arm64Isel.prepare` builds conservative linear live
  intervals over the instruction stream (loop-carried phi uses are kept live
  through the function's last instruction) and assigns the ten call-preserved
  GPRs (`x19`–`x28`) in interval order. Values overlapping all ten regs keep
  the stack-slot fallback. The fixed frame reserves spilling slots, phi
  staging slots, and `x19`–`x28` save slots, so the prologue/epilogue preserve
  the callee-saved regs across calls. `Arm64Isel` owns the allocation map
  (`temp_reg`/`temp_start`/`temp_end`) and classifies immediates (`logimm`,
  mirroring QBE `arm64_logimm`); instruction selection (`sel`) is still an
  identity pass — `emit.sig` renders the opcodes directly.
- **Memory instructions**: `alloca`, `load`, and `store` are lowered to
  AArch64. Static `alloca` is folded into the fixed frame with element sizes
  1/4/8 bytes; dynamic alloca counts are rejected with a diagnostic. Loads and
  stores emit `ldrb`/`ldr w`/`ldr x` and `strb`/`str w`/`str x` per element
  type.
- **Verified** by end-to-end fixtures in `tests/sigIL/`: `test_arm64_main.sigil`
  (exit status 42), `test_arm64_call.sigil` (calls, exit 42),
  `test_arm64_add.sigil`, `test_arm64_integer.sigil`,
  `test_arm64_compare.sigil`, `test_arm64_jmp.sigil`, `test_arm64_jnz_true.sigil`,
  `test_arm64_jnz_false.sigil`, `test_arm64_phi_jnz.sigil`,
  `test_arm64_phi_swap.sigil`, `test_arm64_regalloc_spill.sigil`
  (12 live SSA values → 10 registers plus spills, exit 78), and
  `test_arm64_load_store.sigil` (alloca + i64 store/load round trip, exit 37)
  — each compiled by sigilc, assembled/linked with the AArch64 cross binutils,
  and run under `qemu-aarch64`.

### 23.4 SSA Semantic Verifier

`sigil/semantic.sig` validates a sigIL program before code generation:

- Constant values are validated against their declared types (E017), including
  `i32`/`i64` overflow and pointer constants; `true`/`false` bool literals must
  be used with `i1`-compatible types. Float operands (`3.14`-style) are only
  accepted where `f32`/`f64` is expected.
- Call signatures are checked against declared functions.
- **Typed memory operands**: the parser retains the pointer element type on
  each `load`/`store` operand, and the verifier checks `load` (value+
  element type matching), `store` (value type matching the pointer), and
  `alloca` (constant or temp element count, no result type aliasing) —
  rejected with E007/E006/the E017 family when malformed.
- CFG reachability: every block must be reachable; unreachable code is rejected.
- SSA dominance: every use of a temporary is dominated by its definition.

**Tests:** `tests/sigIL/test_semantic_valid.sigil`, `test_semantic_invalid.sigil`,
`test_semantic_rejected.sigil`, `test_semantic_signatures.sigil`,
`test_semantic_const_args.sigil`, `test_semantic_unreachable.sigil`.

### 23.5 Test Pipeline

sigIL tests are `.sigil` sources driven through `run_all_tests.py --sigIL`. The
runner embeds the `.sigil` source into a generated `.sig` test driver
(`make_sigil_test_driver`), concatenates the lexer core, and compiles the
driver with `sigc` to exercise the Sigma-written compiler components.

### 23.6 Removed Prototype

The former `prototype/` directory (Python lexer, parser, tree-walking
interpreter, and REPL) was deleted in commit `6e8e629`. Its REPL (`shell.py`)
and section of this document are gone; the Python prototype's scope
(expression bindings, loops, predicate chains, recursion, store instances)
is now covered by the real compiler. `tests/test_interpreter.sig` and
`tests/zork_test` remain as orphaned artifacts of that era.

---

## 24. Build System & Test Framework

### 24.1 Build (`build.sh`)

```bash
#!/bin/bash
mkdir -p build/objects

# Generate the NASM error-kind equ block from the consolidated header
# (single source of truth: zork_error_handlers.h). Must run BEFORE the
# .s files are assembled — they %include zork_ids.inc.
python3 tools/gen_zork_ids.py sigc/zork_error_handlers.h sigc/zork_ids.inc

nasm -O0 -f elf64 -g -I sigc/ sigma/main.s -o build/objects/main.o
nasm -O0 -f elf64 -g sigma/lexer.s -o build/objects/lexer.o
nasm -O0 -f elf64 -g -I sigc/ sigma/parser.s -o build/objects/parser.o
nasm -O0 -f elf64 -g -I sigc/ sigma/semantic.s -o build/objects/semantic.o
nasm -O0 -f elf64 -g -I sigc/ sigma/codegen.s -o build/objects/codegen.o

# Compile the Zork Protocol error reporter (single consolidated module)
x86_64-linux-gnu-gcc -O0 -c -nostdlib -fPIC \
    -o build/objects/zork_error_handlers.o sigc/zork_error_handlers.c

# Compile the SIGMA.toml configuration reader (minimal TOML subset)
x86_64-linux-gnu-gcc -O0 -c -nostdlib -fPIC \
    -o build/objects/toml.o sigc/toml.c

x86_64-linux-gnu-ld \
    build/objects/main.o \
    build/objects/lexer.o \
    build/objects/parser.o \
    build/objects/semantic.o \
    build/objects/codegen.o \
    build/objects/zork_error_handlers.o \
    build/objects/toml.o \
    -o build/sigc
```

The compiler is built entirely as a static binary with no libc dependency.

### 24.1b sigilc Build (`Makefile`)

The Makefile builds `build/sigilc` (the Sigma-written sigIL compiler):

| Target       | Purpose                                              |
|--------------|------------------------------------------------------|
| `make`       | Build `build/sigilc` (concatenate cores + `main.sig`, compile with `sigc`) |
| `make test-arm64` | Compile AArch64 fixtures with sigilc, assemble/link with `aarch64-linux-gnu-*`, run under `qemu-aarch64`, verify exit statuses |
| `make test`  | Run the full sigIL suite (`python3 run_all_tests.py --sigIL`) |
| `make clean` | Remove sigilc and build artifacts                    |

### 24.2 Test Framework (`run_all_tests.py`)

The test runner automates the full pipeline for each test:

1. **Compile** the `.sig` file with `qemu-x86_64 ./build/sigc`
2. **Assemble** `build/output.s` with `nasm -f elf64`
3. **Link** with `x86_64-linux-gnu-ld`
4. **Run** the binary under `qemu-x86_64` with optional stdin
5. **Verify** stdout, stderr, and exit code against expected values

It also supports a `--sigIL` mode that drives the sigIL test suite
(`tests/sigIL/*.sigil`) by generating `.sig` test drivers from each fixture
(see § 23.5).

The test framework supports:
- **Expected success**: Tests that should compile, run, and produce specific output
- **Expected failure**: Tests that should fail compilation with a specific error code
- **Halt tests**: Tests that exit via `halt;` with non-zero exit code
- **Runtime stderr checking**: Tests that produce specific runtime errors
- **Compiler warning checking**: Tests that produce specific compiler warnings
- **Stdin input**: Tests that read from stdin
- **Auto-rebuild**: Rebuilds sigc if source files are newer than the binary,
  gated by a binary-integrity smoke check — the runner compiles/assembles/
  links/runs a tiny program through the exact pipeline so a truncated
  `build/sigc` left by a killed rebuild (whose mtime is newer than every
  source) cannot silently pass an mtime-only check.

### 24.3 QEMU Workaround

The test runner explicitly deletes `build/output.s` before each compile because
QEMU user-mode emulation silently ignores the `O_TRUNC` flag, causing file
corruption across successive compilations.

The sigIL suite never touches the main suite's `build/output.s`: it compiles
through `sigc -o` into its own artifacts (`build/sigil_output.s`/`.o`,
`build/sigil_run`, `build/sigilc_driver.s`/`.o`, `build/sigil_arm64.*`), so
`python3 run_all_tests.py` and `make test` (which is
`run_all_tests.py --sigIL`) can be run in parallel.

---

## 25. Sample Programs

### 25.1 Brainfuck Interpreter

File: `programs/bf.sig`

A complete Brainfuck interpreter written in Sigma. Implements:
- 256-byte tape
- Program from argv or stdin
- Instruction set: `> < + - . , [ ]`
- Matching bracket scanning with `scan_forward`/`scan_backward` functions

### 25.2 JSON Parser

File: `programs/test-programs/json_parser.sig`

A JSON parser written in Sigma. Handles objects, strings, numbers, booleans,
and null values.

### 25.3 Calculator

File: `programs/test-programs/calculator.sig`

Interactive calculator with basic arithmetic operations.

### 25.4 Linked List

File: `programs/test-programs/linked_list.sig`

A singly-linked list implementation using store instances for nodes.

### 25.5 Hash Map

File: `tests/test_hash_map.sig` and variants

A hash map implementation using DJB2 hashing with separate chaining,
supporting string keys with explicit length and integer values. Demonstrates
`vec[int]` and `vec[byte]` for buckets, entries, and key storage.

### 25.6 Malloc Coalescing

File: `tests/test_malloc_coalesce.sig`

Demonstrates the free-list coalescing feature of `std/malloc.sig`, where
adjacent freed blocks are merged to prevent heap fragmentation.

### 25.7 Goto-Style State Machine

File: `programs/test-programs/goto.sig`

Sigma has structured control flow only — there is no `goto` statement. This
program demonstrates the idiomatic equivalent: a program-counter state
machine where each logical label is an integer constant, a `store[goto_state]`
carries the `pc`, and a `goto(state, label)` function updates it while a
`limit` loop dispatches on it.

### 25.8 Full-Screen Text Editor

File: `examples/projects/editor.sig`

A nano-style full-screen TUI text editor written entirely in Sigma — the
largest example program to date, and the first to combine the whole stdlib:

- `std/term` — raw mode (`rawon`/`rawoff`), `getkey` with full escape
  sequence decoding (arrows, Home/End, PgUp/PgDn, Del, Ctrl+Q/Ctrl+S),
  `winsize`, ANSI move/write/clear helpers
- `std/fs` — `fopen`/`fread`/`fstat` for loading, `fs.write_file` for saving
- `std/malloc` — heap-backed text buffer grown by doubling
- `std/string` — `strncopy` for the file name

Features: insert/delete characters, Enter splits lines, Backspace joins
lines, Del deletes forward, Tab inserts 4 spaces, cursor movement with
clamping, vertical and horizontal scrolling, a status bar with Ln/Col, an
unsaved-changes save prompt on quit (`y` saves, `n` discards), and Ctrl+S
to save. The text model is one malloc'd byte buffer plus a line-start table
(`vec[int]`) rebuilt on every edit. Editor state (dirty/done) lives in a
single `flags` bitfield updated with compound ops — `op set[flags] |= FLAG_DIRTY`
on edits, `op set[flags] &= ~FLAG_DIRTY` on save, `op set[flags] |= FLAG_DONE`
on quit — and line-table maintenance uses `op set[lst[i]] += 1` / `-= 1`
compounds (§ 13.5). The main loop runs until `(ed[flags] & FLAG_DONE) == 0`.

Key dispatch in `main` uses a `match[k]` statement over the decoded key code
(§ 9.5): arrow/Home/End/PgUp/PgDn keys, Ctrl+Q/Ctrl+S, Backspace, Enter
(`[10, 13]`), Tab, and a `[32..126]` range that inserts printable characters —
the default arm handles anything outside that window.

Build & run (from the repo root):

```text
qemu-x86_64 ./build/sigc examples/projects/editor.sig -o build/editor.s
nasm -f elf64 build/editor.s -o build/editor.o
x86_64-linux-gnu-ld build/editor.o -o build/editor
tmux new-session -d -s edit './build/editor /tmp/demo.txt'
```

---

## 26. Error Reference

### 26.1 Compilation Errors

Diagnostics are namespaced by phase — `error[P###]` (parse), `error[S###]`
(semantic), `error[C###]` (codegen), `error[D###]` (driver/splicer) — plus
`warning[W0##]` for warnings. The numeric suffix keeps the historical E-code
numbering 1:1 where a code survived the phase split.

**P-codes (Parser)**

| Code | Description                                         |
|------|-----------------------------------------------------|
| P001 | Syntax error (general parse failure)                |
| P002 | Unexpected end of file                              |
| P003 | Unclosed delimiter (missing bracket/brace/paren)    |
| P031 | Const-fold failure in a constant expression (undefined name / division by zero) |
| P036 | Reserved keyword used as identifier                 |

**S-codes (Semantic)**

| Code | Description                                         |
|------|-----------------------------------------------------|
| S004 | Binary expression type mismatch (incl. bitwise on non-int) |
| S005 | Const binding type mismatch                         |
| S006 | Return type mismatch                                |
| S007 | Call argument type mismatch                         |
| S008 | Call argument count mismatch                        |
| S009 | Cannot mutate an immutable binding                  |
| S010 | Break used outside a loop                          |
| S011 | Store field type mismatch (fields & store op bodies) |
| S012 | Addr escape (return)                                |
| S013 | Addr escape (store into global)                     |
| S014 | Addr escape (through deref)                         |
| S015 | Addr escape (eval arg)                              |
| S016 | Empty match statement (no cases, no default)        |
| S037 | Typed `expr` bind type mismatch (e.g. `func` signature) |
| S038 | Cannot call a non-function field (e.g. `p.x[args]` where `x` is not a func) |

**C-codes (Codegen)**

| Code | Description                                         |
|------|-----------------------------------------------------|
| C016 | Internal: null statement in function body           |
| C017 | Undeclared namespace                                |
| C018 | Unresolved operation                                |
| C020 | Undefined variable / unsupported built-in constant  |
| C021 | No main function found                             |
| C022 | Program contains no functions                       |
| C023 | Duplicate function                                 |
| C024 | Duplicate namespace                                 |
| C025 | Member access: bad base                             |
| C026 | Member access: too many arguments                   |
| C027 | Member access: array indexing error                 |
| C028 | Member access: variable is not a store              |
| C029 | Member access: unknown field name                   |
| C031 | Division by zero (compile-time constant divisor)    |
| C032 | Unknown variadic type                               |
| C033 | `len` used without preceding `str`                  |
| C034 | `io.in` called without a target argument            |
| C035 | `str` used without following `len`                  |
| C036 | Store field / store global var is not public        |
| C040 | Module member is not public                         |
| C041 | Failed to open the output file for writing          |

**L-codes (Lexer)**

| Code | Description                                               |
|------|-----------------------------------------------------------|
| L001 | Lexer buffer overflow — source file too large            |
| L002 | Unterminated string literal                              |
| L003 | Unterminated block comment                               |
| L004 | Invalid character in source                              |
| L005 | Unknown escape sequence                                  |
| L006 | Malformed `\xNN` hex escape                              |

**D-codes (Driver / module splicer)**

| Code | Description                                         |
|------|-----------------------------------------------------|
| D001 | Namespace path exceeds maximum depth of 3           |
| D024 | Duplicate namespace declaration                     |
| D039 | Module not found (import lists the search paths tried) |
| D041 | Failed to load or write the file                    |
| D042 | Source registry exhausted (too many spliced module files) |

### 26.2 Compiler Warnings (W001-W004)

| Code | Description                                          |
|------|------------------------------------------------------|
| W001 | Limit loop without condition (unbounded)             |
| W002 | Halt with message argument is deprecated             |
| W003 | Duplicate value in match case arm                    |
| W004 | `::` is deprecated — use `.` for all access          |

### 26.3 Runtime Errors

| Error Message                    | Cause                                      |
|----------------------------------|--------------------------------------------|
| Bounds check failed              | Out-of-bounds vec access                   |
| Null pointer dereference         | Access through null pointer                |
| Null value used in expression    | Null value in arithmetic expression        |
| Negative length in read          | `io.in` with negative length               |

### 26.4 sigIL Semantic Verifier Errors (sigilc)

Errors reported by `bootstrap/sigil/semantic.sig` — a **separate error domain**
from the Sigma compiler's codes above (its `E###` numbers are unrelated to the
pre-refactor Sigma E-codes):

| Code | Description                                    |
|------|------------------------------------------------|
| E017 | Constant value invalid for its declared type (overflow, wrong kind, misused bool literal) |

### 26.5 Namespace & Store Dispatch Errors (C017, C018, D024)

These three errors govern how `use` declarations, namespaces, and store-op
dispatch interact. With `use[std.x as y]` aliases, two details matter:

- **C017 checks the call-site name as written.** The namespace registry holds
  *both* the alias and the real name, so after `use[std.io as iop]`,
  `op iop.out[...]` and `op io.out[...]` both pass C017.
- **C018 resolves the alias first.** An unresolved op is reported against the
  *real* store: `iop.bogus` resolves to `io`, so it fails as `io.bogus`.

**C017 — undeclared namespace** (Codegen)

An op statement uses a namespace that was never imported (no matching `use`)
and is not a store defined in the file.

```sigma
declare func[main()] {
    op math.sqrt[4];   // error[C017]: 'math' is not declared
}
```

Note that the check applies to the raw name as written — which is exactly why
aliased imports must register the alias (the use-scan registers the alias
*and* the real name, so `iop` and `io` both resolve).

**C018 — unresolved operation** (Codegen)

The namespace is declared, but the op statement's name matches no op on that
store (and is not an `io` builtin, `halt`, or a global function).

```sigma
use[std.io];

declare func[main()] {
    op io.bogus[1];    // error[C018]: io has no op named 'bogus'
}
```

**D024 — duplicate namespace declaration** (Driver)

The check is **scoped per module** (per file, via the module markers the
splicer emits): two `use` declarations collide only when they appear in the
*same file*. Within one file they collide when their last path components are
the same and at least one import is unaliased, or when both are aliased to
the *same* alias name. The check compares paths (and, for the both-aliased
case, alias names) — so aliasing cannot smuggle in a second copy of the same
module, and two modules named `io` from different parents still collide. The
same stdlib imported by two *different* files coexists — each file binds the
name in its own module scope:

```sigma
use[std.io as iop];
use[std.io];          // error[D024]: duplicate namespace 'io'
```

```sigma
use[std.io];
use[custom.io];       // error[D024]: both end in 'io'
```

Two *aliased* imports of the same module are allowed and coexist — each alias
registers a distinct name, and the shared real name is registered once:

```sigma
use[std.io as iop];
use[std.io as io2];   // ok — iop and io2 both resolve to the io builtins
```

But binding the *same* alias to two stores is rejected: `X` would be
ambiguous, and lookup would silently resolve to whichever table entry the
probe finds first — so the compiler pins the semantics by refusing to compile:

```sigma
use[std.io as X];
use[std.fs as X];     // error[D024]: duplicate alias 'X'
```

---

## 27. sigIL — Sigma Intermediate Language

sigIL is the Sigma Intermediate Language — a type-safe SSA-based intermediate
representation adapted from [QBE](https://c9x.me/compile/)'s IL design, with
stronger type safety, explicit memory semantics, and a cleaner syntax.

The full specification lives in `bootstrap/sigil/SPEC.md`. This section
reproduces the complete spec and includes the example program file.

> **Implementation status:** this spec is no longer aspirational — it is
> implemented by `sigilc`, the Sigma-written sigIL compiler (§ 23). The lexer,
> parser, and SSA semantic verifier are complete; the AArch64 backend has
> straight-line integer ops, control flow, calls, phi parallel copies,
> linear-scan register allocation, and load/store/alloca lowering active. Spec
> sections marked below reflect the reference syntax; the implementation
> tracks `SPEC.md` and the `tests/sigIL/` fixtures for ground truth.

### 27.1 Design Goals

- **Type-safe SSA**: Every value has an explicit, fixed-width type.
- **Memory-safe operations**: Loads/stores carry element type; pointers are
  typed; bounds and null checks are semantically required.
- **Explicit control flow**: No implicit fall-through; all blocks end with a
  terminator (`jmp`, `jnz`, `ret`, `hlt`).
- **Verifiable**: A sigIL program can be validated without running it (type
  checking, dominance, liveness).
- **Familiar syntax**: sigma-language-like braced blocks, `//` comments, `@`
  labels, `%` temporaries.

### 27.2 Types

#### 27.2.1 Primitive Types

| sigIL   | QBE equivalent | Width  | Description          |
|---------|----------------|--------|----------------------|
| `i1`    | —              | 1 bit  | Boolean              |
| `i8`    | `b`            | 8 bit  | Signed byte          |
| `u8`    | —              | 8 bit  | Unsigned byte        |
| `i16`   | `h`            | 16 bit | Signed half-word     |
| `u16`   | —              | 16 bit | Unsigned half-word   |
| `i32`   | `w`            | 32 bit | Signed word          |
| `u32`   | —              | 32 bit | Unsigned word        |
| `i64`   | `l`            | 64 bit | Signed long          |
| `u64`   | —              | 64 bit | Unsigned long        |
| `f32`   | `s`            | 32 bit | Single-precision fp  |
| `f64`   | `d`            | 64 bit | Double-precision fp  |

#### 27.2.2 Pointer Types

```
ptr(<type>)
```

A typed pointer. Arithmetic is only permitted on `ptr(u8)` (byte-addressed).
All other pointer types require `offset` or `field` intrinsics.

Examples:
```
ptr(i32)           // pointer to i32
ptr({ i32, f64 })  // pointer to struct { i32, f64 }
ptr([i8 x 64])     // pointer to 64-byte array
ptr(void)          // opaque pointer (C-compatible)
```

#### 27.2.3 Array Types

```
[<type> x <count>]
```

A fixed-length array. Arrays are value types (copied on assignment) when
stack-allocated, or reference types when accessed through a pointer.

Examples:
```
[i32 x 10]         // 10-element i32 array
[i8 x 256]         // 256-byte buffer
[{ i32, f64 } x 5] // array of 5 structs
```

#### 27.2.4 Structure Types

```
{ <type>, <type>, ... }
```

An anonymous structural type. Fields are accessed by index (0-based) using
the `field` intrinsic.

Examples:
```
{ i32, f64 }                        // 2 fields
{ i32, { i8, i8 }, f64 }           // nested struct (3 fields, inner has 2)
{ ptr(i8), i64 }                    // pointer + length (fat pointer)
```

#### 27.2.5 Named Types

```
type @name = <type>;
```

A named type alias, reusable across functions and data declarations.

Examples:
```
type @Point = { i32, i32 };
type @Buffer = [i8 x 1024];
type @String = { ptr(u8), i64 };    // fat pointer: buf + len
```

### 27.3 Values

#### 27.3.1 Temporary Values

```
%<name>
```

A temporary (SSA variable). Defined exactly once, used any number of times.

Examples:
```
%x      %ptr     %counter    %tmp_1
```

#### 27.3.2 Constants

```
<type> <literal>
```

All constants are typed.

| Literal form   | Type  | Example              |
|----------------|-------|----------------------|
| `i32 42`       | i32   | `i32 42`             |
| `i64 -7`       | i64   | `i64 -7`             |
| `i1 1`         | i1    | `i1 1`               |
| `f32 3.14`     | f32   | `f32 3.14`           |
| `f64 2.71e0`   | f64   | `f64 2.71e0`         |

#### 27.3.3 Global Symbols

```
@<name>
```

A global function, data label, or named type.

```
@main       @puts       @heap_start
```

#### 27.3.4 Block Labels

```
@<name>:
```

A basic block label, followed by a colon. The entry block may have
parameters (phi-like) for receiving arguments from predecessors.

```
@start:
@loop:
@end:
```

### 27.4 Program Structure

```
// Top-level items:

type @name = <type>;                     // Type alias

const <type> @name = <literal>;          // Manifest constant

data @name = { <init>, ... };            // Static data

func <ret_type> @name(<params>) {        // Function definition
    @entry:
        %t1 = op ...
        jmp @next

    @next:
        %t2 = op ...
        ret <type> %t1
}
```

#### 27.4.1 Function Declaration

```
func <ret_type> @name(<param_type> %param, ...) {
    <blocks>
}
```

A function takes typed parameters and returns a single typed value (`void`
for no return value).

Example:
```
func i32 @add(i32 %a, i32 %b) {
@entry:
    %sum = add i32 %a, %b
    ret i32 %sum
}
```

#### 27.4.2 Export / Visibility

```
pub func i32 @main() { ... }          // exported (C-visible)
func i32 @helper() { ... }            // internal
```

The `pub` keyword makes a symbol externally visible (emitted as a global
symbol in the output).

### 27.5 Instructions

#### 27.5.1 Terminators

Every block must end with exactly one terminator.

| Instruction          | Description                          |
|----------------------|--------------------------------------|
| `ret <type> %val`   | Return value from function           |
| `ret void`          | Return from void function            |
| `jmp @target`       | Unconditional branch                 |
| `jnz %cond, @t, @f` | Branch if %cond (i1) is true         |

#### 27.5.2 Arithmetic

Binary operations take two operands of the same type and produce a result
of that type.

```
%r = add <type> %a, %b       // addition
%r = sub <type> %a, %b       // subtraction
%r = mul <type> %a, %b       // multiplication
%r = div <type> %a, %b       // signed division
%r = udiv <type> %a, %b      // unsigned division
%r = rem <type> %a, %b       // signed remainder
%r = urem <type> %a, %b      // unsigned remainder
```

Unary operations:
```
%r = neg <type> %a           // arithmetic negation
%r = not <type> %a           // bitwise NOT
```

#### 27.5.3 Bitwise

```
%r = and <type> %a, %b
%r = or  <type> %a, %b
%r = xor <type> %a, %b
%r = shl <type> %a, %b       // shift left
%r = shr <type> %a, %b       // logical shift right
%r = sar <type> %a, %b       // arithmetic shift right
```

#### 27.5.4 Comparison

All comparisons produce `i1`. Operands must be same type.

```
%r = ceq  <type> %a, %b      // equal
%r = cne  <type> %a, %b      // not equal
%r = cslt <type> %a, %b      // signed less than
%r = csle <type> %a, %b      // signed less or equal
%r = csgt <type> %a, %b      // signed greater than
%r = csge <type> %a, %b      // signed greater or equal
%r = cult <type> %a, %b      // unsigned less than
%r = cule <type> %a, %b      // unsigned less or equal
%r = cugt <type> %a, %b      // unsigned greater than
%r = cuge <type> %a, %b      // unsigned greater or equal
```

#### 27.5.5 Memory

```
// Load: reads <type> from address %ptr
%val = load <type>, ptr(<type>) %ptr

// Store: writes <type> to address %ptr
store <type> %val, ptr(<type>) %ptr

// Stack allocation:
%ptr = alloca <type>, i64 %count     // stack-allocates count*sizeof(type) bytes
%ptr = alloca <type>                  // stack-allocates 1 element

// Heap allocation (requires runtime):
%ptr = call ptr(void) @malloc(i64 %size)
```

Memory safety:
- Load/Store require the pointer element type to match the access type.
- Out-of-bounds access is UB unless bounds-checked.
- Null pointer dereference is UB unless null-checked.
- The `chk` instruction can insert runtime checks:

```
// Bounds check:
chk bounds %ptr, <type>       // panic if ptr is out of bounds for its allocation
chk null %ptr                 // panic if ptr is null
```

#### 27.5.6 Pointer Operations

```
// Address of a global or alloca:
%ptr = addr @global_name

// Offset a pointer by bytes:
%ptr2 = offset ptr(u8) %base, i64 %bytes

// Get struct field pointer:
%fptr = field ptr({ i32, i64 }) %struct, i32 0    // field 0 (i32)
%fptr = field ptr({ i32, i64 }) %struct, i32 1    // field 1 (i64)

// Get array element pointer:
%eptr = elem ptr([i32 x 10]) %arr, i64 %index

// Cast pointer type:
%ptr2 = bitcast ptr(<type_a>) %ptr, ptr(<type_b>)
```

#### 27.5.7 Conversion

```
// Integer extension (zero/sign):
%r = zext i8 %val to i32          // zero-extend i8 → i32
%r = sext i8 %val to i32          // sign-extend i8 → i32

// Integer truncation:
%r = trunc i64 %val to i32        // truncate i64 → i32

// Float-integer conversion:
%r = fptosi f64 %val to i32       // f64 → i32 (signed)
%r = fptoui f64 %val to i32       // f64 → i32 (unsigned)
%r = sitofp i32 %val to f64       // i32 → f64
%r = uitofp i32 %val to f64       // u32 → f64

// Float extension/truncation:
%r = fext f32 %val to f64         // f32 → f64
%r = ftrunc f64 %val to f32       // f64 → f32

// Bit reinterpretation:
%r = bitcast <type_a> %val to <type_b>
```

#### 27.5.8 Copy / Phi

```
// Copy (identity):
%r = copy <type> %val

// Phi node:
%r = phi @block1 %val1, @block2 %val2, ...
```

#### 27.5.9 Function Calls

```
// Call with return value:
%result = call <ret_type> @function(<type> %arg1, ...)

// Call without return value:
call void @function(<type> %arg1, ...)
```

### 27.6 Data Definitions

```
data @name = { <init>, ... };
```

Initializers:
```
b <string>      // Byte string (null-terminated)
i8 <val>        // Single 8-bit value
i32 <val>       // Single 32-bit value
i64 <val>       // Single 64-bit value
f32 <val>       // Single 32-bit float
f64 <val>       // Single 64-bit float
skip <n>        // Skip n bytes (zero-filled)
addr @global    // Address of a global symbol
```

Example:
```
data @message = { b "Hello", b 0 }
data @numbers = { i32 1, i32 2, i32 3, i32 4 }
data @mixed = { i64 0xff, b "string", skip 8, addr @other_global }
data @buffer = { skip 256 }
```

### 27.7 Memory Safety Verification

sigIL programs SHOULD be verifiable by a static analyzer pass before code
generation. The verifier checks:

1. **SSA dominance**: Every use of a temporary is dominated by its definition.
2. **Type consistency**: All operands match the expected types of their
   instruction.
3. **Block termination**: Every block ends with exactly one terminator.
4. **Pointer validity**: Pointer arithmetic is constrained to `ptr(u8)` or
   explicit `field`/`elem` intrinsics.
5. **Phi completeness**: Phi nodes have entries for all predecessor blocks.

Optional runtime checks (inserted by the verifier or frontend):
- **Null check**: Before any `load`/`store`, check pointer is non-null.
- **Bounds check**: Before any `elem`/`offset`, check index/offset is within
   bounds.
- **Arithmetic overflow**: On `add`/`sub`/`mul`, check for overflow (sat or
   panic).

### 27.8 Differences from QBE IL

| Feature               | QBE                              | sigIL                                   |
|-----------------------|----------------------------------|-----------------------------------------|
| Type suffixes         | `w`, `l`, `s`, `d`, `b`, `h`    | `i8`, `i16`, `i32`, `i64`, `f32`, `f64` |
| Pointer types         | `R` slot / memory ref           | `ptr(T)` explicit                       |
| Structural types      | `type :name = { field_defs }`   | `{ T1, T2 }` anonymous + `type @N = T`  |
| Function syntax       | `function $name(args){...}`     | `func <ret> @name(params) { ... }`      |
| Terminators           | Implicit fall-through allowed    | Required explicit terminator            |
| Memory access         | `loadw`, `storeb`, etc.         | `load i32`, `store i8`, etc.            |
| Safety                | None                             | Optional bounds/null checks, type-safe  |
| Variable-length types | Not supported                   | `[T x N]` fixed arrays, `{ ... }` structs|
| Calling convention    | Hardcoded for x64 SysV          | Abstracted ABI (SysV default)           |

### 27.9 Example Programs

The following examples are drawn from `bootstrap/sigil/SPEC.md` and
`bootstrap/sigil/example.sigil`, demonstrating sigIL syntax through
progressively complex programs.

#### 27.9.1 Hello World

```sigil
pub func i32 @main() {
@entry:
    %msg = addr @hello_str
    call void @puts(ptr(i8) %msg)
    ret i32 0
}

data @hello_str = { b "Hello, World!", b 0 }
```

#### 27.9.2 Euclidean Algorithm (GCD)

```sigil
pub func i32 @gcd(i32 %a, i32 %b) {
@loop:
    %r = rem i32 %a, %b
    %cond = ceq i32 %r, 0
    jnz %cond, @done, @step

@step:
    %a2 = copy i32 %b
    %b2 = copy i32 %r
    jmp @loop

@done:
    ret i32 %b
}
```

#### 27.9.3 Array Sum with Types

```sigil
type @Arr = [i32 x 100];

pub func i32 @sum(ptr(@Arr) %arr, i32 %n) {
@entry:
    %zero = copy i32 0
    jmp @loop

@loop:
    %i  = phi i32 @entry %zero, @next %i1
    %acc = phi i32 @entry %zero, @next %acc1
    %done = csge i32 %i, %n
    jnz %done, @end, @body

@body:
    %elem_ptr = elem ptr(@Arr) %arr, i64(sext i32 %i)
    %val = load i32, ptr(i32) %elem_ptr
    %acc1 = add i32 %acc, %val
    jmp @next

@next:
    %i1 = add i32 %i, 1
    jmp @loop

@end:
    ret i32 %acc
}
```

#### 27.9.4 Struct with Bounds Check

```sigil
type @Pair = { i32, f64 };

pub func f64 @get_y(ptr(@Pair) %pairs, i32 %idx) {
@entry:
    %ub = csge i32 %idx, 10
    jnz %ub, @panic, @ok

@ok:
    %idx64 = sext i32 %idx to i64
    %pair_ptr = elem ptr([@Pair x 10]) %pairs, i64 %idx64
    %y_ptr = field ptr(@Pair) %pair_ptr, i32 1
    %y = load f64, ptr(f64) %y_ptr
    ret f64 %y

@panic:
    call void @panic_handler(ptr(i8) %msg)
    ret f64 0.0
}

data @msg = { b "index out of bounds", b 0 }
```

#### 27.9.5 Simple Arithmetic — Return 42

```sigil
pub func i32 @the_answer() {
@entry:
    ret i32 42
}
```

#### 27.9.6 Conditional — Absolute Value

```sigil
pub func i32 @abs(i32 %x) {
@entry:
    %neg = cslt i32 %x, 0
    jnz %neg, @negate, @done

@negate:
    %x_neg = sub i32 0, %x
    ret i32 %x_neg

@done:
    ret i32 %x
}
```

#### 27.9.7 Loop — Factorial with Phi Nodes

```sigil
type @FactResult = i32;

pub func i32 @factorial(i32 %n) {
@entry:
    jmp @loop

@loop:
    %i      = phi i32 @entry 0, @body %i_next
    %result = phi i32 @entry 1, @body %r_next
    %done   = ceq i32 %i, %n
    jnz %done, @end, @body

@body:
    %i_next  = add i32 %i, 1
    %factor  = add i32 %i, 1          // factor = i + 1
    %r_next  = mul i32 %result, %factor
    jmp @loop

@end:
    ret i32 %result
}
```

#### 27.9.8 Structs and Field Access

```sigil
type @Point = { i32, i32 };           // x, y
type @Rect  = { @Point, @Point };     // top-left, bottom-right

pub func i32 @area(ptr(@Rect) %r) {
@entry:
    %tl_ptr   = field ptr(@Rect) %r, i32 0
    %tl_x_ptr = field ptr(@Point) %tl_ptr, i32 0
    %tl_x     = load i32, ptr(i32) %tl_x_ptr
    %br_ptr   = field ptr(@Rect) %r, i32 1
    %br_x_ptr = field ptr(@Point) %br_ptr, i32 0
    %br_x     = load i32, ptr(i32) %br_x_ptr
    %tl_y_ptr = field ptr(@Point) %tl_ptr, i32 1
    %tl_y     = load i32, ptr(i32) %tl_y_ptr
    %br_y_ptr = field ptr(@Point) %br_ptr, i32 1
    %br_y     = load i32, ptr(i32) %br_y_ptr
    %w = sub i32 %br_x, %tl_x
    %h = sub i32 %br_y, %tl_y
    %a = mul i32 %w, %h
    ret i32 %a
}
```

#### 27.9.9 Arrays and Element Access

```sigil
type @Buffer = [i32 x 256];

pub func i32 @sum_array(ptr(@Buffer) %buf, i32 %count) {
@entry:
    %zero = copy i32 0
    jmp @loop

@loop:
    %i    = phi i32 @entry %zero, @next %i1
    %sum  = phi i32 @entry %zero, @next %sum1
    %done = csge i32 %i, %count
    jnz %done, @end, @body

@body:
    %idx64 = sext i32 %i to i64
    %elem_ptr = elem ptr(@Buffer) %buf, i64 %idx64
    %val  = load i32, ptr(i32) %elem_ptr
    %sum1 = add i32 %sum, %val
    jmp @next

@next:
    %i1 = add i32 %i, 1
    jmp @loop

@end:
    ret i32 %sum
}
```

#### 27.9.10 Memory-Safe Pointer Operations

```sigil
pub func i32 @safe_read(ptr([i32 x 10]) %arr, i32 %idx) {
@entry:
    %oob = csge i32 %idx, 10
    %neg = cslt i32 %idx, 0
    %bad = or i1 %oob, %neg
    jnz %bad, @panic, @ok

@ok:
    %idx64 = sext i32 %idx to i64
    %elem_ptr = elem ptr([i32 x 10]) %arr, i64 %idx64
    %val = load i32, ptr(i32) %elem_ptr
    ret i32 %val

@panic:
    ret i32 0
}
```

#### 27.9.11 Data Section with Globals

```sigil
data @hello = { b "Hello, sigIL!", b 10, b 0 }
data @primes = {
    i32 2, i32 3, i32 5, i32 7, i32 11,
    i32 13, i32 17, i32 19, i32 23, i32 29
}
data @metadata = {
    i64 42,
    addr @hello,
    skip 32
}

pub func ptr(i8) @get_message() {
@entry:
    %msg = addr @hello
    ret ptr(i8) %msg
}
```

#### 27.9.12 Fibonacci (Recursive)

```sigil
pub func i32 @fib(i32 %n) {
@entry:
    %base1 = csle i32 %n, 1
    jnz %base1, @base, @recurse

@base:
    ret i32 %n

@recurse:
    %n1    = sub i32 %n, 1
    %n2    = sub i32 %n, 2
    %f1    = call i32 @fib(i32 %n1)
    %f2    = call i32 @fib(i32 %n2)
    %result = add i32 %f1, %f2
    ret i32 %result
}
```

#### 27.9.13 Main Entry Point

```sigil
pub func i32 @main() {
@entry:
    %a1 = call i32 @abs(i32 -5)
    %f5 = call i32 @factorial(i32 5)
    %sum = call i32 @sum_array(ptr(@Buffer) @data_arr, i32 4)
    %f10 = call i32 @fib(i32 10)
    %v = call i32 @safe_read(ptr([i32 x 10]) @data_arr, i32 3)
    %v2 = call i32 @safe_read(ptr([i32 x 10]) @data_arr, i32 99)
    %result = add i32 %a1, %f5
    %result2 = add i32 %result, %sum
    %result3 = add i32 %result2, %f10
    %final = add i32 %result3, %v
    ret i32 %final
}

data @data_arr = { i32 2, i32 3, i32 5, i32 7 }

---

## 28. Future Directions

### 28.1 Type-Aware Codegen

A plan exists to make the codegen aware of variable types so it can emit
correctly-sized loads/stores (`byte` vs `qword`) instead of treating everything
as 64-bit:

- Extend the local symbol table with type information
- Add `cg_type_from_str()` helper
- Add byte-sized load/store emit helpers
- Support `byte` element access in `vec`

### 28.2 Planned Features

- Subtyping (`int.positive`, `float.probability`)
- `matrix`/`tensor` operations
- `math.*` symbolic operations (sum, integrate, grad, minimize)
- `over` collection iteration
- Compile-time exhaustiveness analysis
- Full self-hosted compiler (Sigma compiler written in Sigma)
- Additional standard library modules

### 28.7 Function Types & Function Pointers

Implemented in the assembly `sigc`:

- `func[<params>] return[<ret>]` as a type constructor (`TYPE_FUNC` AST node,
  `KIND_FUNC` in the type graph), with structural type equality.
- `addr[func]` produces a function pointer; indirect calls (`fp[args]`,
  `eval fp[args]`) type-check arguments like direct calls (S007/S008) and
  null-check before `call rax` at runtime.
- Typed `expr[func[..] return[..]][name]` binds verify the signature (S037);
  nullable `func[..] | null` unions work; `ptr[func[..]]` is rejected.

Implemented since the initial write-up: func-typed store consts callable as
`store[cb][args]`, func consts as store-instance initializers with `mut`
rebinding, direct calls through store-instance func fields (including nested
chains `p.inner.cb[args]`), S038 diagnostics for non-callable fields, and
S011 signature parity for dot-form rebinds (see § 12.6).

Still ahead:
- **`sigilc` parity** — the self-hosted compiler (`bootstrap/sigil/`) is a
  separate implementation and needs a parallel effort for function types.

### 28.3 Architecture Goals

- Remove the semantic pass duplication of the symbol table in codegen
- Function return type checking at call sites
- Argument type checking at call sites
- String/bool-specific operations in codegen
- Better error recovery (multiple errors per compilation)
- Incremental compilation

### 28.4 Short Term

- Complete semantic analysis
- Expand standard library
- More tests and diagnostics

### 28.5 Medium Term

- **Self-hosting** — rewrite the compiler in Sigma
- Code generation optimizations
- ARM64, RISC-V targets
- Linker integration

### 28.6 Long Term

- Networking, threading, crypto libraries
- Package manager and build tooling
- Formal verification
- ABI stabilization for C FFI
- LSP server

---

## 29. References & Influences

Sigma was not built in a vacuum. These projects shaped it:

- **QBE** (https://c9x.me/compile/, MIT) — a small, portable backend compiler by
  Quentin Carbonneaux. sigIL is directly inspired by QBE's IL, and the sigil
  backends mirror QBE's `targ.c` / `abi.c` / `isel.c` / `emit.c` structure.
- **glibc, musl** — studied for bootstrap-critical syscall and startup code.
- **NASM** — x86-64 assembly and ELF emission.
- **Early C compilers, Ken Thompson's B, PDP-11 B** — bootstrapping from nothing.
- **Zig** (https://ziglang.org/) — a modern systems language learning from C.

### 29.1 Why These References?

Each project answers the same question differently:
- **QBE**: "What's the smallest optimizing compiler backend?"
- **Ancient C / B / First C**: "How do you bootstrap from nothing?"
- **PDP-11 B**: "What does a language for a specific machine look like?"
- **Zig**: "What does a modern systems language look like learning from C's mistakes?"
- **GCC**: "How do you build a compiler that targets everything?"
- **glibc / musl / nasm**: "How do the fundamental layers below a language work?"

Sigma's answers differ from all of them — but it stands on their shoulders.

---

## Appendix A: Codegen Register Allocation

The Sigma codegen (codegen.s) uses these x86-64 register conventions:

| Register | Usage                                      |
|----------|--------------------------------------------|
| `rax`    | Return value, accumulator, syscall number  |
| `rbx`    | General temporary, callee-saved            |
| `rcx`    | Parameter 4, loop counter                  |
| `rdx`    | Parameter 3, syscall arg 3                 |
| `rsi`    | Parameter 2, syscall arg 2                 |
| `rdi`    | Parameter 1, syscall arg 1                 |
| `r8`     | Parameter 5                                |
| `r9`     | Parameter 6                                |
| `r10`    | Temporary                                  |
| `r11`    | Temporary                                  |
| `r12-r15`| Callee-saved                               |
| `rbp`    | Stack frame base pointer                   |
| `rsp`    | Stack pointer                              |

## Appendix B: NASM Template Output

The codegen produces NASM assembly files with this structure:

```nasm
global _start
section .text
_start:
    mov rdi, [rsp]          ; argc
    lea rsi, [rsp+8]        ; argv
    call main               ; call user's main
    mov rax, 60             ; SYS_exit
    xor rdi, rdi
    syscall

main:
    push rbp
    mov rbp, rsp
    sub rsp, <frame_size>   ; allocate stack frame
    ; ... generated code ...
    mov rsp, rbp
    pop rbp
    ret
```

## Appendix C: Codegen Internals — How Assembly Is Emitted

### C.1 BSS Variable Emission

The codegen's first pass over the AST (`prog_loop_bss`) scans for all variable
declarations and emits them in the BSS section. The dedup system
(`bss_defined_names` array, 500 entries) prevents duplicate declarations.

Variable names are mangled with store prefixes: a field `count` in store `io`
becomes `var_io_count` in the assembly output. This prevents naming collisions
between different stores.

### C.2 Collision Detection

The codegen includes a comprehensive collision detection system
(`bss_register_name`) that checks whether a proposed BSS variable name
would collide with any existing store-prefixed variable. It builds the
combined `<store>_<var>` string on the stack and compares it against
the registration.

### C.3 Label Generation

A global `label_counter` is incremented for each unique label. Labels follow
the pattern `.L_<type>_<counter>`:

- `.L_limit_start_0`, `.L_limit_done_0` — Loop start/done labels
- `.L_func_epilogue_0` — Function epilogue labels
- `.L_pred_0` — Predicate arm labels
- `.L_and_done_0`, `.L_or_done_0` — Short-circuit eval labels
- `.L_if_next_0`, `.L_if_done_0` — Conditional chain labels

### C.4 Stack Frame Management

For each function, the codegen emits:

1. **Prologue**: `push rbp` / `mov rbp, rsp`
2. **Stack allocation**: `sub rsp, <frame_size>`
3. **Parameter spilling**: Parameters from registers are stored to stack slots
   at negative offsets from `rbp`
4. **Local variable slots**: Allocated at positive offsets from `rbp`
5. **Epilogue**: `mov rsp, rbp` / `pop rbp` / `ret`

The stack frame size is computed by `emit_stack_prologue` which walks local
variable declarations and assigns each a unique stack offset.

### C.5 Nullable Variable Runtime Checks

Variables with nullable types (`int|null`, etc.) are registered in the
`nullable_var_table`. When the codegen loads such a variable, it emits:

```nasm
cmp rax, 0
je .null_value_fail
```

followed by `.null_value_fail:` which prints "Runtime error: null value in expression"
and exits.

### C.6 Bounds Check Emission

Vec variables with known sizes have bounds checks emitted for all element
accesses. The check compares the index against the stored length (which is
in the qword immediately preceding the vec data in memory):

```nasm
pop rbx                    ; index
cmp rbx, [rax - 8]         ; compare against stored length
jae .bounds_check_fail     ; if >= length, fail
```

### C.7 Null Pointer Dereference Checks

Every `deref[ptr]` and `qword[ptr]` operation emits a null check:

```nasm
cmp rax, 0
je .null_deref_fail
```

with the fail block printing "Null pointer dereference" and exiting.

## Appendix D: Semantic Pass Internals

### D.1 Type Graph Construction

The semantic pass builds a type graph from the type pool. When it encounters
a `parse_type` call, it resolves keywords to type graph nodes:

```nasm
parse_type:              ; called during parsing
    cmp dword [rbx], TT_INT_KW    → type_ptr_int
    cmp dword [rbx], TT_STR_KW    → type_ptr_str
    cmp dword [rbx], TT_BOOL_KW   → type_ptr_bool
    cmp dword [rbx], TT_BYTE_KW   → type_ptr_byte
    cmp dword [rbx], TT_FLOAT_KW  → type_ptr_float
    cmp dword [rbx], TT_VOID_KW   → type_ptr_void
    cmp dword [rbx], TT_NULL_KW   → type_ptr_null
```

### D.2 Type Compatibility (sem_types_conflict)

The type compatibility function (`sem_types_conflict`) implements:

1. **Any compatibility**: TYPE_ANY is compatible with everything
2. **Same-kind comparison**:
   - PRIMITIVE: compare name_ptr strings
   - UNION: check if the other type matches either branch
   - VEC: compare element types recursively
   - NULL-NULL: always compatible
3. **Cross-kind comparison**:
   - NULL + UNION: compatible if union contains NULL in either branch
   - Non-union + UNION: compatible if non-union type matches a union branch
   - Everything else: incompatible

### D.3 Escape Analysis Logic

The escape prevention system (`sem_check_addr_escape`, `sem_check_addr_store_global`,
`sem_check_eval_args_addr_escape`) uses a shared helper `sem_get_addr_local_name`
that:

1. Checks if the node is `AST_ADDR_EXPR` targeting an `AST_IDENTIFIER`
2. Checks if the identifier is a local variable (index >= global count)
3. Returns the name_ptr if both conditions are met, or 0 otherwise

The escape check paths then determine the target type:
- **Return**: Reject if the return value contains `addr[local]` (S012)
- **Store to global identifier**: Reject if target is global (S013)
- **Store through deref**: Always reject (S014)
- **Eval argument**: Reject (S015)

### D.4 Store Field Type Validation

When the semantic pass sees `op set[store[field]] = value`, it:
1. Looks up `store` in the `store_field_type_table`
2. Looks up `field` in the store's field declarations
3. Compares the value's type against the declared field type
4. Reports S011 on mismatch

## Appendix E: Parser Internals

### E.1 Recursive Descent Structure

The parser (`sigma/parser.s`) is a hand-written recursive descent parser with
one-token lookahead. Key function layout:

- `parse_tokens` — Entry point, creates AST_PROGRAM
- `parse_block` — Parse `{ ... }` block body
- `parse_expression` — Parse expressions with precedence climbing
- `parse_type` — Parse type expressions
- `parse_store` — Parse `store[name] { ... }` declarations
- `parse_func` — Parse `declare func[name(...)] return[type] { ... }`
- `parse_op` — Parse `declare op[name(...)] = body;`
- `parse_pred` — Parse `declare pred[type][name(...)] = expr;`
- `parse_const_top` — Parse top-level `const[type][name] = value;`

### E.2 Error Recovery

When a parse error is detected, `parse_err` calls `report_parse_error` which
sets the Zork error globals and jumps to `.done`. The parser does not attempt
error recovery — it stops on the first error.

### E.3 AST Memory Pool

All AST nodes are allocated from a 10 MB arena (`ast_memory_pool`) using
bump allocation. The `ast_alloc(rdi=size)` function returns the current
allocation pointer and advances it by `size`. There is no deallocation —
the pool is discarded after codegen completes.

## Appendix F: Lexer Internals

### F.1 Character Classification

The lexer uses a 256-byte character classification table (`char_class`):

| Class   | Characters                                      |
|---------|-------------------------------------------------|
| C_NULL  | Non-printable / invalid                         |
| C_SPACE | Space, tab, newline, carriage return            |
| C_ALPHA | Letters, underscore, extended ASCII (> 127)     |
| C_DIGIT | 0-9                                             |
| C_PUNCT | All operator and punctuation characters          |
| C_QUOTE | `"` (string literal start)                      |

### F.2 Keyword Table Lookup

The keyword table is a sorted array of 47 entries, each 24 bytes:
`(string_ptr, length, token_type)`. When an identifier is tokenized, the lexer
walks the table comparing string and length. If no match is found, the token
is `TT_IDENTIFIER`.

### F.3 String Decoding

String literals are decoded into a string buffer (`str_buf`, 4096 bytes).
Escape sequences (`\n`, `\t`, `\r`, `\0`, `\\`, `\"`, `\xNN`) are decoded
at lex time. The emitted TT_STRING token stores a pointer into the internal
string buffer (not the source text), with `len` set to the decoded length.

### F.4 Token Array Limits

The token array holds up to 4096 tokens (98304 bytes at 24 bytes each). The
combined token array (stdlib + user) holds up to 8192 tokens.

## Appendix G: Example Programs in Detail

### G.1 Comprehensive I/O Example

```sigma
use[std.io];

declare func[main()] return[void] {
    // String output
    op io.out[str]["Hello, "];
    
    // Integer output
    expr[n] = 42;
    op io.out[int][n];
    op io.out[str]["\n"];
    
    // Byte output
    op io.out[byte][65];           // prints 'A'
    op io.out[str]["\n"];
    
    // Boolean output
    op io.out[bool][true];         // prints '1'
    op io.out[str]["\n"];
    
    // Mixed variadic output
    op io.out[str]["n = "][int][n][str]["\n"];
    
    // println convenience
    op io.println[int][n];         // prints "42\n"
    
    // Read line from stdin
    vec[byte][buf] size[64];
    expr[bp] = addr[buf];
    eval io.readln[bp, 63];
    
    // Print what was read
    op io.out[str][bp];
    op io.out[str][": read\n"];
    
    // Integer input
    expr[val] = 0;
    expr[vp] = addr[val];
    vec[byte][ibuf] size[16];
    expr[ip] = addr[ibuf];
    eval io.in_int[ip, 16, vp];
    op io.out[str]["got: "];
    op io.out[int][val];
    op io.out[str]["\n"];
};
```

### G.2 Memory and Pointers Example

```sigma
declare func[main()] return[void] {
    // Stack buffer with bounds
    vec[byte][buf] size[16];
    expr[bp] = addr[buf];
    
    // Write bytes
    op set[deref[bp]] = 72;        // 'H'
    op set[deref[bp + 1]] = 105;   // 'i'
    op set[deref[bp + 2]] = 0;     // null terminator
    
    // Print as string
    op io.out[str][bp];
    op io.out[str]["\n"];
    
    // Qword access
    vec[int][vals] size[4];
    expr[vp] = addr[vals];
    op set[qword[vp]] = 1000;
    op set[qword[vp + 8]] = 2000;
    
    // Read back via eval
    expr[a] = qword[vp];
    expr[b] = qword[vp + 8];
    op io.out[int][a];
    op io.out[str][", "];
    op io.out[int][b];
    op io.out[str]["\n"];
};
```

### G.3 Control Flow and Functions Example

```sigma
use[std.io];

declare func[factorial(n)] return[int] {
    if[n <= 1] {
        return[1];
    };
    n * factorial[n - 1]
} return;

declare func[fibonacci(n)] return[int] {
    if[n <= 1] {
        return[n];
    };
    fibonacci[n - 1] + fibonacci[n - 2]
} return;

declare func[main()] return[void] {
    // For loop
    limit[i = 1][i <= 5][i += 1] {
        expr[f] = factorial[i];
        op io.out[str]["factorial("];
        op io.out[int][i];
        op io.out[str][") = "];
        op io.out[int][f];
        op io.out[str]["\n"];
    };
    
    // While loop with break
    expr[n] = 0;
    limit[][n < 20][n += 1] {
        expr[f] = fibonacci[n];
        if[f > 50] {
            break;
        };
        op io.out[int][f];
        op io.out[str][" "];
    };
    op io.out[str]["\n"];
    
    // Nested loops
    limit[i = 0][i < 3][i += 1] {
        limit[j = 0][j < 3][j += 1] {
            expr[prod] = (i + 1) * (j + 1);
            op io.out[int][prod];
        };
        op io.out[str][", "];
    };
    op io.out[str]["\n"];
};
```

### G.4 Store Instance Example

```sigma
use[std.io];

store[point] {
    var[x];
    var[y];
    
    declare op[reset()] {
        op set[x] = 0;
        op set[y] = 0;
    };
    
    declare op[move(dx, dy)] {
        op set[x] = x + dx;
        op set[y] = y + dy;
    };
}

declare func[main()] return[void] {
    // Create instances
    expr[p1] = point[x = 10, y = 20];
    expr[p2] = point[x = 100, y = 200];
    
    // Read fields
    op io.out[int][point[x]];      // 10
    op io.out[str][", "];
    op io.out[int][point[y]];      // 20
    op io.out[str]["\n"];
    
    // Call store op
    op point.move[5, 3];
    op io.out[int][point[x]];      // 15
    op io.out[str][", "];
    op io.out[int][point[y]];      // 23
    op io.out[str]["\n"];
    
    // Second instance
    op io.out[int][p2[x]];         // 100
    op io.out[str][", "];
    op io.out[int][p2[y]];         // 200
    op io.out[str]["\n"];
};
```

## Appendix H: Keywords by Token ID

The full mapping of keywords to numeric token IDs (defined in `sigma/lexer.s`):

```nasm
TT_INT        equ 1      TT_FLOAT      equ 2
TT_STRING     equ 3      TT_IDENTIFIER equ 4
TT_DECLARE    equ 10     TT_FUNC       equ 11
TT_STORE      equ 12     TT_EXPR       equ 13
TT_OP         equ 14     TT_EVAL       equ 15
TT_PRED       equ 16     TT_LIMIT      equ 17
TT_BASE       equ 18     TT_USE        equ 19
TT_CONST      equ 20     TT_MUT        equ 21
TT_VAR        equ 22     TT_RETURN     equ 23
TT_HALT       equ 24     TT_SET        equ 25
TT_OF         equ 26     TT_SIZE       equ 27
TT_OVER       equ 28     TT_WRT        equ 29
TT_TO         equ 30     TT_AS         equ 31
TT_TRUE       equ 32     TT_FALSE      equ 33
TT_NULL       equ 34     TT_VOID       equ 35
TT_SYM        equ 36     TT_NUM        equ 37
TT_ANY        equ 38     TT_BOOL_KW    equ 39
TT_INT_KW     equ 40     TT_FLOAT_KW   equ 41
TT_STR_KW     equ 42     TT_COMPLEX_KW equ 43
TT_VEC_KW     equ 44     TT_MATRIX_KW  equ 45
TT_TENSOR_KW  equ 46     TT_UNKNOWN    equ 47
TT_INFTY      equ 48     TT_ADDR       equ 90
TT_DEREF      equ 91     TT_BYTE_KW    equ 92
TT_BREAK      equ 93     TT_IF         equ 94
TT_ELIF       equ 95     TT_ELSE       equ 96
TT_PUBLIC     equ 97     TT_PRIVATE    equ 98
TT_NEWLINE    equ 99     TT_PTR_KW     equ 100
TT_DOUBLE_COLON equ 101  TT_MATCH      equ 102
TT_SHL        equ 103    TT_SHR        equ 104
TT_TILDE      equ 105    TT_AMP_EQ     equ 106
TT_PIPE_EQ    equ 107    TT_CARET_EQ   equ 108
TT_SHL_EQ     equ 109    TT_SHR_EQ     equ 110
TT_EOF        equ 0
```

---

> **Sigma** — A systems language for the determined few who appreciate the beauty of explicit control, zero-cost abstractions, and the raw power of assembly hiding just beneath the surface of a structured syntax.
