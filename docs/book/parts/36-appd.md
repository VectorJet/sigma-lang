# Appendix D: Planned Features

This appendix collects planned designs that are **not implemented** in the current toolchain. Nothing here is accepted by
`sigc` today unless the main chapters say so. Each section names the chapter
the feature belongs to.

## D.1 Haul: the package manager (Chapter 24)

Chapter 24 describes what ships: `build.sig` programs, tasks, libraries and
the build cache. Haul is the planned package manager above that layer. It
is a post-1.0 feature: no `haul` command, `HAUL.toml`, `HAUL.lock`,
registry or package fetching exists yet. The design so far:

### D.1.1 Overview

Haul operates on projects that contain either a `SIGMA.toml` or a
`HAUL.toml` (or both). Its primary tasks:

- dependency resolution: fetching libraries from registries;
- version conflict resolution: ensuring all dependencies are compatible;
- build orchestration: invoking the compiler with the correct flags and
  module paths;
- publishing: packaging and uploading libraries to registries;
- locking: pinning exact versions for reproducible builds.

Registry model: Haul supports multiple registries. The default is the
Official Sigma Registry, managed by the Sigma project; community registries
can be added through configuration.

### D.1.2 `HAUL.toml` and `SIGMA.toml`

Haul respects both configuration files, with the following precedence:

1. `SIGMA.toml` defines the project root, compiler flags, and global mode.
   It may also contain a `[haul]` table with dependency information.
2. `HAUL.toml` contains dependency declarations, registry URLs, and build
   settings.

Nested Haul contexts:

- If a subdirectory contains a `HAUL.toml`, it is treated as a separate
  package.
- Each package resolves its own dependencies relative to its `HAUL.toml`.
- All dependencies from all nested `HAUL.toml` files are aggregated by the
  top-level Haul invocation, and conflicts are resolved globally.

Example `HAUL.toml`:

```toml
[package]
name = "myapp"
version = "0.1.0"
authors = ["Alice <alice@example.com>"]
edition = "1.0"

[dependencies]
"std.math" = "1.2.0"
"std.io" = { version = "0.8.0", registry = "community" }
"foo/bar" = { git = "https://github.com/foo/bar", branch = "main" }

[build]
mode = "mixed"
optimize = "O2"
```

Dependency sources:

- Registry: `"lib.name" = "version"` fetches from the default or named
  registry.
- Git: `{ git = "url", branch = "branch" }`.
- Local path: `{ path = "../my-lib" }`, for development.


### D.1.3 Haul and `build.sig`

Haul sits above the build file layer. The two compose cleanly:

```
project/
├── HAUL.toml
├── build.sig
└── src/
```

| Concern | Handled by |
|---|---|
| Dependencies, versions, registries | Haul |
| Downloads and package caching | Haul |
| Publishing and locking | Haul |
| Compilation and linking | `build.sig` |
| Target generation, artifacts | `build.sig` |

`haul build` uses the project's `build.sig` when one is present, feeding
it the resolved dependency paths; otherwise Haul derives compiler flags
from the TOML configuration directly (Section D.1.6). Both directions work
alone: `sigc --build` needs no Haul installation, and pure-TOML projects
need no `build.sig`.

### D.1.4 Commands

| Command | Description |
|---|---|
| `haul init` | Creates a new `HAUL.toml` (or `SIGMA.toml` with `[haul]`) in the current directory |
| `haul add <dep> [version]` | Adds a dependency; without a version, fetches the latest compatible version |
| `haul remove <dep>` | Removes a dependency |
| `haul update` | Updates all dependencies to the latest compatible versions (respecting `HAUL.lock`) |
| `haul build` | Compiles the project and all dependencies (invoking the compiler with the correct flags) |
| `haul run [args]` | Builds (if necessary) and runs the executable with arguments |
| `haul publish` | Packages and uploads the library to the configured registry |
| `haul lock` | Generates or updates `HAUL.lock` with exact versions and checksums |

### D.1.5 Version resolution and locking

Haul uses semantic versioning (SemVer 2.0) for version resolution:

- Compatibility: `1.2.3` means `^1.2.3`, allowing `1.x.x` but not `2.0.0`.
- Exact: `=1.2.3` pins exactly that version.
- Wildcard: `*` means latest, discouraged for production.

Resolution algorithm:

1. Collect all direct and transitive dependencies.
2. Compute the compatible version set for each package.
3. Resolve conflicts by picking the latest compatible version (inclusive of
   the current lock file).
4. If a conflict cannot be resolved (for example, lib A needs `foo 1.0`
   and lib B needs `foo 2.0`), Haul halts with a detailed conflict report
   and asks for user input, or accepts `--override` to install the newer
   version.

The lock file (`HAUL.lock`) pins exact versions and source hashes, ensures
reproducible builds across machines, and is committed to version control:

```toml
[locked]
"std.math" = { version = "1.2.3", hash = "sha256:abc...", source = "registry" }
"foo/bar" = { version = "git:main#a1b2c3d", source = "git" }
```

### D.1.6 Build integration

Haul invokes the Sigma compiler with the appropriate flags:

| Flag | Derived from |
|---|---|
| `--mode` | `SIGMA.toml` or `HAUL.toml` `[build].mode` |
| `--optimize` | `[build].optimize` |
| `--target` | `[build].target` (default: host) |
| `--root` | Path to `SIGMA.toml` |
| `--dependency` | Paths to all resolved dependency modules |

Dependency discovery: Haul passes dependency paths to the compiler via
`-L` or `--module-path` flags, so `use[lib]` resolves to the correct
version.

Output: Haul places build artifacts in `build/` (or a configurable
directory) and the final binary in `bin/`, relative to the `HAUL.toml`
root.

### D.1.7 Publishing

`haul publish` packages a library for upload to a registry.

Prerequisites:

- `HAUL.toml` must have `[package]` fields (name, version, authors).
- The package must be valid Sigma code (it must pass compilation).
- The author must have registry credentials (configured via
  `haul login`).

Publishing steps:

1. Run `haul build` to ensure the package compiles.
2. Create a tarball of the source, excluding build artifacts but including
   `HAUL.lock` for reproducibility.
3. Upload the tarball and metadata to the registry.
4. The registry stores the versioned package permanently.

Registry metadata tracks the package name, version, dependencies, source
hash (for integrity), and the minimal Sigma version required (based on
language features used).

### D.1.8 Registry management

Haul can be configured to use multiple registries:

| Registry | Purpose |
|---|---|
| Official | Managed by the Sigma project; contains vetted, stable libraries |
| Community | User-curated registries (optional) |
| Private | In-house registries for proprietary code |

Configuration:

```toml
[registries]
official = "https://haul.example.com"
community = "https://community.haul.example.com"
```

The default is the Official Registry. If a registry is named in a
dependency (`"std.math" = { version = "1.0", registry = "community" }`),
Haul uses that registry.

### D.1.9 Version conflict resolution

When a conflict occurs, Haul:

1. prints a detailed report showing which packages require which versions;
2. halts with a prompt if interactive, or exits with error H001 if not;
3. accepts `--override` to force the newer version, with a warning about
   potential incompatibility.

Example conflict output:

```
[Haul] Version conflict detected:
  - myapp requires std.math 1.2.0
  - libbar (required by myapp) requires std.math 2.0.0
  - libbaz (required by libbar) requires std.math 2.1.0

[Haul] Cannot resolve conflict automatically.
  Options:
    - Update myapp to use std.math 2.x (update myapp's dependencies)
    - Override using --override (will install std.math 2.1.0)
    - Reject (exit)
```

### D.1.10 Build profiles

Haul supports common build profiles:

| Profile | Flags | Purpose |
|---|---|---|
| `debug` | `-O0 -g` | Fast compile, full debug info (the default) |
| `release` | `-O2` | Optimized, no debug symbols |
| `size` | `-Os` | Optimized for code size |
| `profile` | `-O2 -g` | Optimized with symbols (for profiling) |

Select with `haul build --profile release`.

### D.1.11 Workspace support

A workspace is a directory containing multiple packages, each with its own
`HAUL.toml`, sharing a common top-level `HAUL.toml` (or `SIGMA.toml` with
`[haul.workspace]`):

```toml
[haul.workspace]
members = ["lib1", "lib2", "app"]
```

`haul build` in the workspace root builds all members, sharing dependency
resolution.

### D.1.12 Haul diagnostic codes

The H codes are reserved for Haul. No current tool reports them.

| Code | Scenario |
|---|---|
| H001 | Version conflict (unresolved) |
| H002 | Registry unavailable / network error |
| H003 | Package not found in registry |
| H004 | Invalid `HAUL.toml` syntax |
| H005 | Lock file out of date (run `haul update` or `haul lock`) |
| H006 | Authentication failure (publishing) |
| H007 | Circular dependency detected |


## D.2 Debugging, profiling and tooling (Chapter 27)

Chapter 27 describes the tools that ship. These are designed but not
built; none of the flags, modules or commands below is accepted today.

### D.2.1 Compile-time dumps and timing

| Flag | Description |
|---|---|
| `-Z time-passes` | Prints timing for each compilation phase (lexing, parsing, semantic, codegen, assembly) |
| `-Z dump-ast` | Dumps the AST after semantic analysis |
| `-Z dump-ir` | Dumps the sigIL before code generation |
| `-Z dump-cfg` | Dumps the control flow graph (as DOT) for each function |
| `-Z no-parallel` | Disables parallel compilation |
| `-Z emit-llvm` | Emits LLVM IR instead of sigIL |
| `-Z dump-ctv` | Dumps every compile-time value after constant folding (Section 21.10) |
| `-Z cte-verbose` | Prints every compile-time execution step |
| `-O3`, `-Os` | Vectorization and further optimization; a size-specific level |

Today `--ast`, `-S` and `-j 1` cover part of this (Section 27.1).

### D.2.2 Richer debug information

DWARF types and local variables, and backtraces that name source files and
lines (`main (main.sig:12)`) instead of `function+offset`.

### D.2.3 Runtime debugging (`std::debug`)

The `std/debug` module provides runtime debugging utilities that are
stripped out in release builds (`mode["release"]`, Section 24.4):

```sigma
use[std::debug];

func main[] {
    debug::assert[x > 0];          // panics if false (debug only)
    debug::log["Starting process"]; // prints to stderr (debug only)
    debug::trace["value = ", x];   // trace with multiple args (debug only)
}
```

The compiler treats `debug::assert` as a no-op in release builds; the call
is removed entirely, giving zero overhead in production. When a
runtime panic occurs (bounds check, null deref, union mismatch), the Zork
runtime prints a stack trace if `-g` was used (DWARF unwind).

### D.2.4 Instrumentation (`-pg`)

Pass `-pg` to instrument the binary for gprof (or perf with DWARF):

```bash
sigc main.sig -pg -g
./build/main
gprof ./build/main gmon.out
```

### D.2.5 A standalone benchmark module (`std::bench`)

Benchmarks ship as `std::test` items (Section 27.11.4). A standalone
module with closure bodies and a summary table is planned:

The `std/bench` module provides a micro-benchmarking harness. You can pass
a closure or a function pointer as the benchmark body:

```sigma
use[std::bench];

func bench_add[] return[void] {
    expr x = add[10, 20];
}

func main[] {
    // Using a function pointer:
    bench::run["add_int", addr[bench_add], 1_000_000];

    // Using a closure (captured values are immutable copies):
    expr radix = 10;
    bench::run["add_base", closure[value[radix]][] return[void] {
        add[radix, 20];
    }, 1_000_000];

    bench::summary[];   // prints median, min, max, throughput
}
```

Output:

```
Benchmark    Iterations    Total (ms)    Median (ns)    Throughput (ops/s)
add_int      1,000,000     12.3          12.1           82,644,628
```

The `--bench` flag runs only the benchmark and exits.

### D.2.6 Malloc debugging (`-C debug-malloc`)

The heap allocator can be compiled with canaries and fence posts:

```bash
sigc main.sig -C debug-malloc
```

In safe code, the compiler rejects the double frees and use-after-frees it
finds (S017, S018). `-C debug-malloc` exists for the code the compiler cannot
check: `@unsafe` functions, `@asm`, and foreign libraries. It detects:

- double free;
- use-after-free;
- buffer overflows (write past the allocated size);
- memory leaks (reported on exit).

Output:

```
[Sigma] Memory error: use-after-free at address 0x... (freed at main.sig:12)
```

The runtime codes R005 (use-after-free), R006 (double free) and R007
(buffer overflow) are reserved for it.

### D.2.7 Tracing (`std::trace`, `-C trace`)

The `std/trace` module provides a system call tracer similar to `strace`,
built into the runtime:

```sigma
use[std::trace];

func main[] {
    trace::enable[];            // start tracing syscalls
    io::print["hello"];
    trace::disable[];
    trace::dump[];              // print the trace buffer
}
```

Output:

```
[Trace] sys_write(fd=1, buf=0x..., len=6) -> 6
```

The compile-time flag `-C trace` enables tracing for the entire
program without code changes.

### D.2.8 Crash reports

A signal handler in the runtime that turns a crash into a Zork report
(R004) with a backtrace:

```
[Zork][Runtime] error[R004]: Segmentation fault
 --> (at program counter 0x402012)
  = Attempted to access invalid memory address 0x0.
```

### D.2.9 Editor and documentation tools

| Tool | Purpose |
|---|---|
| `sigc lsp` | Language Server Protocol: diagnostics, completion, hover, go-to-definition, renaming |


## D.3 Standard library extensions (Chapter 25)

### D.3.1 Symbolic math (`std::sym`)

A runtime companion to the compile-time `sym` type (Section 21.4):

```sigma
store symbolic {
    op var[self: symbolic, name: str] return[sym] { ... }
    op add[self: symbolic, a: sym, b: sym] return[sym] { ... }
    op mul[self: symbolic, a: sym, b: sym] return[sym] { ... }
    op grad[self: symbolic, f: sym, x: sym] return[sym] { ... }
    op integrate[self: symbolic, f: sym, x: sym] return[sym] { ... }
    op evaluate[self: symbolic, e: sym, bindings: noescape slice[any]] return[f64] { ... }
}
```

The store is named `symbolic` because `sym` is the reserved type name of
the formulas themselves (Section 21.4, Appendix B). `sym` operations fold
at compile time (Chapter 21); runtime evaluation is available for dynamic
symbolic computation.

### D.3.2 Other planned modules

- `std::unicode`: UTF-16 and UTF-32 conversion, and normalization forms
  beyond the NFC that `std::text::idna` provides.
- `std::graphics`: 2D and 3D rendering through Vulkan or OpenGL bindings.
- Binary data formats (MessagePack, CBOR) in `std::encoding`.
- HTTP connection pooling, HTTP/2, proxies, a cookie jar and multipart
  forms (`std::http`).


## D.4 Compiler internals (Chapter 28)

### D.4.1 Purity as the unit of parallel compilation

Today each module compiles in one process and modules compile in parallel
(Section 28.3). The design below parallelizes inside a module:

Sigma's purity rules (Chapter 21) let the compiler go beyond file-level
parallelism: purity is the unit of parallel compilation. The compiler
builds a reference graph over functions, types, constants, and modules:

- nodes: functions, types, constants, modules;
- edges: dependencies between them;
- independent subgraphs: parallel compilation jobs.

Pure functions have no hidden inputs, so their subgraphs are provably
independent and compile simultaneously across worker threads. Where state
changes at compile time — an explicit `@comptime` block, a mutable `@comptime`
binding — the compiler knows exactly where the barriers are, because
compile-time state change is explicit by design (Section 22.5.1). The
compiler never has to ask "could some hidden compile-time action have
touched this?"; it can reason:

```
pure A ──┐
pure B ──┼──> pure C
pure D ──┘
stateful E   ← barrier: everything after E waits on it
```

A, B, and D compile concurrently; C waits for its inputs; anything
depending on the stateful node waits for the barrier.

Graph maintenance is O(1) per dependency edge: nodes record references as
they resolve during semantic analysis, so scheduling reads a structure the
compiler already builds instead of re-analyzing source.

Because comptime evaluation is deterministic and mostly pure — constant
folding, type construction, arbitrary-precision arithmetic, range proofs, packed
layout validation — results are memoizable: same inputs always produce the
same outputs, so cached comptime results double as incremental-build
artifacts. Explicitly stateful comptime is the special case that invalidates,
not the default that needs invalidation checking.

Scheduling policy: coarse-grained tasks (modules, subgraphs of the type
graph), memoized comptime results shared between workers, and work stealing
across compiler workers. Fine-grained per-function tasks are avoided; thread
overhead would dominate. This is synchronous-and-asynchronous compilation
by configuration: `-j N` controls how much of the graph runs concurrently,
and the default rules make more of the graph concurrent rather than less.

### D.4.2 A runtime written in Sigma (Chapter 31)

Today the runtime is portable sigIL linked with each program. The design
below writes it in Sigma with `@sigil` blocks and packages it as a library
(`libruntime.a` / `libruntime.so`):

#### Syscall stubs

Syscall stubs provide a uniform interface to the kernel. They are
implemented as functions of the `sys` module, using `@sigil` blocks:

```sigma
// runtime/sys.sig
func write[fd: i64, buf: noescape ptr[u8], len: i64] return[i64] = @sigil x86_64 {
    %rax = const i64 1
    %rdi = arg fd
    %rsi = arg buf
    %rdx = arg len
    %result = syscall %rax, %rdi, %rsi, %rdx
    ret i64 %result
};

func read[fd: i64, buf: noescape ptr[u8], len: i64] return[i64] = @sigil x86_64 {
    %rax = const i64 0
    %rdi = arg fd
    %rsi = arg buf
    %rdx = arg len
    %result = syscall %rax, %rdi, %rsi, %rdx
    ret i64 %result
};

// ... open, close, mmap, munmap, exit, etc.
```

The `sys` module selects the correct `@sigil` block based on the target
architecture at compile time.

#### Allocation helpers

The runtime provides low-level memory primitives used by `std/mem`:

- `__malloc[size: i64] return[voidptr]`, allocating via `mmap`;
- `__free[p: voidptr]`, deallocating via `munmap`.

These are implemented in Sigma using the syscall stubs:

```sigma
// runtime/malloc.sig
store malloc {
    // mmap an anonymous page
    op alloc[self: malloc, nbytes: i64] return[voidptr] = @sigil x86_64 {
        %rax = const i64 9          // SYS_mmap
        %rdi = const i64 0          // addr = NULL
        %rsi = arg nbytes
        %rdx = const i64 0x3        // PROT_READ | PROT_WRITE
        %r10 = const i64 0x22       // MAP_ANONYMOUS | MAP_PRIVATE
        %r8  = const i64 -1         // fd = -1
        %r9  = const i64 0          // offset = 0
        %result = syscall %rax, %rdi, %rsi, %rdx, %r10, %r8, %r9
        ret ptr(void) %result
    };
}
```

The runtime's `malloc` is a simple `mmap` wrapper; the stdlib provides a
more sophisticated first-fit allocator on top. The runtime primitives deal
in bare `voidptr` and sit inside the unsafe boundary (Section 5.15).
Ownership begins at `std/mem`, whose `malloc` returns `own voidptr`
(Section 25.5.3).

#### Linking and compilation

The runtime compiles to a static library (`libruntime.a`) or a shared
object (`libruntime.so`). By default it is statically linked into every
Sigma executable:

```bash
# Compile runtime.sig to an object file
sigc runtime.sig --lib -o libruntime.o
ar rcs libruntime.a libruntime.o
```

Linking:

```bash
sigc main.sig -L. -lruntime -o main
```

Static linking (default) embeds the runtime in the executable, with zero
external dependencies. Dynamic linking uses `--shared-runtime` and links
against `libruntime.so`, useful for updates or reducing binary size.

#### Bootstrapping the runtime

During bootstrap, the runtime is written in assembly (NASM / GNU as). Once
the Sigma compiler is self-hosting, the runtime is rewritten in Sigma using
`@sigil` blocks, and the compiled runtime binary is byte-identical to the
assembly version.

Bootstrap path:

1. Assembly `_start`, syscall stubs, and panic handlers.
2. The bootstrap compiler (`sigc`) compiles the Sigma-written runtime.
3. The new runtime is used for all subsequent compilations.


### D.4.3 Native Sigma backends (Chapter 32)


The final step implements the architecture-specific backends (Chapter 30)
in Sigma, so the compiler translates sigIL to assembly without an external
tool:

- `backend_x86_64.sig`, `backend_aarch64.sig`, and `backend_riscv.sig` are
  Sigma stores.
- Each backend consumes a sigIL AST (in memory) and emits text assembly.
- The main driver now includes both the frontend and the native backend,
  producing the executable `sigma-2`.

Compilation:

```bash
./sigma-1 compiler/main.sig -o compiler.sigil         # emit sigIL for the whole compiler
./build/sigil -e main -t amd64_sysv compiler.sigil > compiler.s   # temporary backend
x86_64-linux-gnu-gcc -static -nostdlib compiler.s -o sigma-2      # the full compiler
```

Verification:

1. `sigma-2` must pass the test suite.
2. `sigma-2` compiled with `sigma-2` must produce a binary identical to
   `sigma-2` (self-consistency).
3. The test suite must pass on all supported architectures (x86-64,
   AArch64, RISC-V).

Once verified, `sigil` (and QBE) is no longer needed. The compiler is fully self-hosting
and can be compiled with itself.



## D.5 Language features (Chapters 2, 23, 26)

### D.5.1 The `op[...]` operation type (Section 2.2)

- Arguments: the same as `func`, but producing an operation descriptor, a
  store-bound callable.
- Not first-class: `addr[op]` cannot be taken except through `func`, because
  the backend treats the two identically. Operations lower to function
  types (Chapter 13).

### D.5.2 `dyn` container dimensions (Section 2.5)

A `dyn` size specifier, as in `array[i32, dyn]`, for runtime-determined
lengths: a fat pointer `{ addr: rawptr[i32], len: u64 }` similar to `str`,
backed by heap allocation or a borrowed memory slice.

### D.5.3 Diagnostics in other forms (Chapter 23)

**A natural-language pass.** By default the grammar engine produces structured, deterministic messages.
An optional NLP pass (compiler flag `--zork-nlp`) can:

- improve sentence flow, such as "the variable x" to "variable x";
- add contextual synonyms based on the programmer's region (future);
- provide typo suggestions, such as "Did you mean 'x'?".

NLP can be disabled (`--zork-nlp=off`) for purely deterministic,
grammar-only diagnostics.

**Localization.** The word lexicon and grammar templates can be translated to other
languages. Localization is not planned for V1, but the architecture
supports it.

### D.5.4 C++ FFI (Chapter 26)

Status: not implemented, and not planned for V1. The reasons:

- C++ name mangling is platform-dependent (Itanium, MSVC) and not
  standardized.
- C++ exceptions require unwinding metadata (DWARF, ARM EHABI) that
  Sigma's runtime does not provide.
- C++ templates and overloaded functions introduce complexity that Sigma's
  type system cannot fully represent.

Workaround: expose C++ functions through `extern "C"` wrappers, a small
C++ shim that calls the C++ code and exports a C-compatible API, compiled
separately and linked with the Sigma binary at the C ABI boundary.

### D.5.5 Deferred language constructs (Chapters 6, 10, 22)

`sigc` 0.1 does not accept three constructs that this book specifies:

**`range[T]` values.** A range literal is accepted as a `match` pattern
only; in value position `0..10` is S006 ("This expression is not
supported yet"), and `range[int]` in a type position is C051 (unknown
type). The planned value type holds `start` and `end` as a compile-time
value, for use as a container dimension and in contract conditions
(Section 6.10). `over[...]` bounds are written `a to b` or `a until b`.

**`base[...]` clauses.** A `base` clause is S006 today; write the guard as
an `if` (Section 10.9.4). The planned clause is sugar over that guard, with
the compiler proving that the recursive call decreases toward it.

**Declarations and recursion in `@comptime`.** A `func` declared inside a
`@comptime` block is S006, and a recursive call inside a `@comptime`
function is S060, because the recursive argument is not a compile-time
value. Iterate with `over` in a `@comptime` block instead (Chapter 22).

**Effects and handlers (Sections 17.9.4, 17.9.5, 18.5.8).** Code after
`resume`, resuming more than once, handlers evaluated at compile time, and
handlers that reach across tasks or threads are not planned for V1: each
needs a captured stack, which the design avoids. Grants for a whole
dependency, in `SIGMA.toml`, belong with Haul. Enforcing a grant at run
time is the operating system's part.

```cpp
// wrapper.cpp
extern "C" {
    int cpp_add(int a, int b) {
        return MyClass::add(a, b);  // call C++ code
    }
}
```
