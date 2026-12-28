# libsig architecture

`sigma/lib/std` is libsig, Sigma's standard library. The implementation lives
in the layered directories below. Small top-level facades (`fs.sig`, `io.sig`,
`net.sig`, `thread.sig`, `time.sig`) preserve the familiar imports and re-export
the APIs that belong there. `build.sig` selects the hosted modules that make up
the Linux standard-library build; target-specific GBA code has its own build
path.

## Layers and dependency rules

    core  <-  alloc  <-  collections  <-  io/fs  <-  sync/net
      ^         ^              ^
      |         |              +-- encoding (JSON/TOML/YAML/XML/INI/CSV; io::writer for output)
      +-- platform (syscall, VM, atomics; linux/{amd64,arm64,rv64})

* `core` is freestanding: no libc, OS, allocator, threads or executor.
* Dependencies point only toward lower layers; `net` and the `io` runtimes are
  never mandatory for ordinary I/O. Programs link only the layers they import.
* Runtime startup code is separate from libsig, so freestanding programs,
  applications and kernels do not share initialisation machinery.

## Design influences (not imported source)

* musl: correctness, smallness, direct Linux syscalls, static linking.
* Rust std: familiar `std::net`, `std::fs` and I/O API shapes and error kinds;
  libsig implements its own interfaces and syscall plumbing.
* Zig std: explicit allocators, allocator-backed collections, target-aware
  low-level utilities, explicit `Io`.
* Tokio: scheduler / reactor / executor split, cancellation (later).

## Allocator contract (stabilise first)

`allocate`, `resize`, `free`; explicit alignment; failure is a returned value,
not an abort; allocator state travels with the allocator value. Arena,
fixed-buffer, page and general allocators are built on this interface; no
collection invents its own allocation strategy.

## Runtime boundary

libsig is separate from program startup code (`runtime/`). A freestanding
program, a hosted application and a kernel each select their own entry and
initialisation; `core` never assumes any of them. Allocator state is passed
explicitly rather than reached through globals.

## Async and colourless I/O

There is no separate `std::async`: concurrency is part of `std::io`, after
Zig 0.16's `Io`. `io::runtime` is an interface value, and `io::async`,
`io::concurrent`, `io::await` and `io::cancel` run work through whichever
runtime the caller passes. The runtimes are library code: one native thread
per unit (`io::threaded`), stackful tasks on one thread (`io::tasks`), and a
worker pool (`io::pool`). Scheduler and reactor live there, not in the
compiler; `async` is not a language keyword.

I/O through a runtime (`rt.read` / `rt.write` / `rt.sleep`, or the slice
forms `io::read_on` / `io::write_on` / `io::sleep_on`) is colourless: on the
task runtime the calling task is suspended until its descriptor is ready or
its deadline passes, and the scheduler waits on all of them in one ppoll(2);
on the threaded runtime they are plain blocking calls. Call sites do not
change when the selected runtime changes. See `async/README.md` for the
module map.

## Current implementation status

| Area | Status |
|---|---|
| `core`, `alloc`, `collections` | Implemented; freestanding foundations and allocator-backed data structures |
| `platform`, `io`, `fs`, `net`, `sync`, `time` | Implemented; synchronous Linux hosted APIs and three-target support where applicable |
| `fmt` | Modular Rust-style brace and Go-style percent formatting; 128-bit integers, f32/f64, named/dynamic arguments, pointer/type/rune verbs, pretty Debug builders, custom callbacks and allocator-backed buffers |
| `encoding` | JSON, TOML 1.0, YAML 1.2, XML 1.0 (read and write), INI, CSV (read) over one document tree; each passes its conformance suite (`tools/tasks/formats.sigs`, see encoding/README.md) |
| `text` | `regex` (linear time: a lazy DFA, groups and short texts by trial with memory); `idna`: UTS #46 ToASCII, Punycode, NFC over generated Unicode 16.0 tables (`idna_tables`, tools/unicode/genidna.sigs), passes IdnaTestV2 |
| `process` | `args`, read-only `env`, and child processes: `cmd` (spawn/run/redirects), `proc` (parallel pool), `chain` (pipes) |
| `io` concurrency | `runtime` interface, `future[T]`, threaded and stackful task runtimes, worker pool, endpoint adapters, cancellation; see async/README.md |
| `crypto` | Hashes (MD5, SHA-1/2/3, SHAKE, BLAKE2/3), HMAC/KMAC/Poly1305, AES/GCM, ChaCha20-Poly1305, HKDF/PBKDF2/scrypt/Argon2, PHC password strings, salts/nonces/keys, X25519/Ed25519/P-256/P-384 ECDSA+ECDH, RSA PKCS #1 v1.5/PSS verification, X.509 RFC 5280 path validation (policies, name constraints, CRL/OCSP, CT), hex/base64/PEM/DER; see crypto/README.md |
| `test` | The `std::test` harness and its driver, used by the repository's suites |

The original first slice (core, allocators, platform, I/O, collections) is
complete. The detailed module notes below describe the current implementation,
not a migration plan.

The format specifications and conformance suites for `encoding` are
downloaded into `build/external/formats` by `tools/formats/fetch-refs.sigs`.

## Implemented so far

* `alloc/allocator.sig` — `allocator` store: context + `alloc`/`resize`/`free`
  function pointers; ops `alloc` (error on failure), `resize` (in place only),
  `free`, `realloc` (resize, else alloc+copy+free); `no_alloc/no_resize/no_free`
  defaults; `AllocError`. Addresses are i64 (0 = failure) as in `std/mem`.
  Zig's `remap` is not yet included.
* `alloc/arena.sig` — chunked arena over a parent allocator; last-allocation
  resize/free; `reset` (keeps newest chunk) and `deinit`.
  Test: `tests/integration/libsig/arena_basic.sig` (3 targets, `make test`).
* `alloc/page.sig` — stateless mmap-per-allocation allocator (alignment <= 4096).
* `alloc/fixed.sig` — bump allocator over a caller-provided buffer.
* `alloc/general.sig` — size-class (16..2048) free-list allocator over a parent,
  large requests passed through; live-byte tracking and leak report at `deinit`.
  Tests: `tests/integration/libsig/{page_fixed,general}.sig`.
* `alloc/pool.sig` — equal-sized items from parent chunks, free-list recycling,
  `create`/`destroy`, also usable as an allocator for requests up to item size.
* `alloc/slab.sig` — Bonwick-style slab cache (4096-byte aligned slabs, header
  found by address mask, partial list); empty slabs go back to the parent, one
  is retained. Objects up to 1024 bytes. Test: `tests/integration/libsig/pool_slab.sig`.
* `core/memory.sig` — alignment/power-of-two arithmetic, overlap test, typed
  loads/stores at i64 addresses. `alloc/allocator.sig` now uses it.
* `core/bytes.sig` — fill/copy/move/compare/find over byte ranges (word-at-a-time
  when aligned, bytewise otherwise), little/big-endian reads and writes at any
  alignment, byte swaps. Freestanding: this is what memcpy/memset are made of.
* `core/endian.sig` — bounds-checked little- and big-endian reads/writes over
  byte slices, with fixed-width 16/32/64-bit forms. Tests:
  `tests/integration/libsig/endian_slices.sig`.
* `core/floatconv.sig` — exact decimal text <-> f64 after Go's strconv
  (800-digit decimal, atof slow path, ftoa roundShortest): `parse_f64`
  correctly rounded, `format_f64` shortest round-trip. Verified on 20k
  random bit patterns plus subnormal and halfway cases against Python.
* `encoding/` — format parsers over `encoding/document`; see its README.
* `crypto/` — cryptography on caller buffers, wide-integer field arithmetic; see its README.
* `core/slices.sig` — generic slice[T] ops (equal, index_of, find, flip, copy,
  prefix/suffix, ...) plus `sum`/`min_of`/`max_of` over any `num` element
  type; T is inferred from the slice: `slices::sum[xs[..]]`.
* `core/sort.sig` — in-place `sort` for any `num`, `sort_by` and
  `sort_stable_by` with a closure for the order. No allocation. Tests:
  `tests/integration/libsig-unit/sort_test.sig`.
* `core/order.sig` — `min`, `max`, `clamp` generic over `num` (NaN-ignoring
  for floats). Float-free, so arm32/GBA code can import it.
* `core/strings.sig` — byte classification, str compare/search/trim, FNV-1a hash,
  `parse_i64` (overflow-checked, `ParseError`), `write_i64`. No allocation.
  Tests: `tests/integration/libsig/{core_bytes,core_text}.sig`.
* `core/types.sig` — integer limits, size constants, `Ordering`, `span` (half-open range).
* `core/errors.sig` — `CoreError` (shared failure vocabulary), Linux raw-syscall
  errno convention (`check_syscall`, `from_errno`), `require`/`unreachable`.
* `core/integers.sig` — overflow tests, checked/saturating arithmetic (i128 for
  mul), floor/ceil division, popcount/clz/ctz/rotates/bswap/mul_hi, gcd, isqrt,
  checked pow.
* `core/math.sig` — f64 classification and bit access, NaN/inf, sign,
  trunc/floor/ceil/round, rem, min/max, interpolation, and elementary functions
  (`sqrt`, `exp`, `log`, `sin`, `cos`, `tan`, `pow`).
  Tests: `tests/integration/libsig/core_num.sig`.
  Language notes: `^` is exponentiation (XOR is `^^`); `range`, `size`, `base`,
  `addr`, `swap`, `reverse` are reserved words.

## Compiler-lowered I/O (temporary)

`io::out`, `io::print`, `io::in` and `io::scan` are lowered by the current
compiler per argument type (`io_builtin` in `sigma/compiler/features/io/check.sig`,
runtime in `runtime/sigma_rt.sigil`). `print` and `scan` take any number of
arguments. This is stdlib knowledge hardcoded in the compiler and must not
carry over to the next compiler: there they become ordinary libsig functions
over language-level variadics / compile-time type dispatch, with the same
signatures. Everything else in `io/` (reader, writer, buffered, terminal,
format) is plain library code and must not depend on these four.
* `io.sig` — `io::write` / `io::read`: the raw write(2)/read(2) system calls
  (sigIL `syscall`, lowered per target); everything under `io/` builds on them.
* `io/writer.sig`, `io/reader.sig` — context + function-pointer interfaces
  (like `alloc/allocator`); sinks/sources: file descriptor, fixed memory
  buffer (`sink`/`source`), discard. Errors are `core::CoreError`.
* `io/buffered.sig` — `bufw`/`bufr` over any writer/reader with a caller-supplied
  buffer (allocation-free); lines, bytes, peek; each is again a writer/reader.
* `io/format.sig` — integers, hex, bool, UTF-8 char, padding, f64 (fixed precision,
  scientific above 1e18) on a writer. Plain library code, no compiler support.
* `fmt/` — layered formatting with independent Rust-style brace (`format`)
  and Go-style percent (`printf`) frontends over shared `FormatSpec` and
  renderers. Includes primitive integer/text/float/pointer presentation,
  positional and named arguments, dynamic width/precision, custom formatter
  callbacks, compact/pretty Debug builders for lists/sets/tuples/structs/maps,
  a UTF-8 cursor, shared errors and an explicit-allocator output buffer.
  Brace formatting combines Rust's fill/alignment and `$` dynamic operands
  with Go's sign-aware zero padding and alternate radix prefixes. The percent
  frontend covers Go's common primitive verbs, indexing and flags, including
  exact binary/hex float forms. `format_to` and `formatf_to` never choose
  stdout or allocate; `Buffer` supplies Sprintf-style convenience builders.
  The buffer borrows append/checkpoint/rewind ergonomics from Tsoding's
  `nob.h` without global scratch state. Tests:
  `tests/integration/libsig/fmt.sig` (amd64, arm64, rv64).
* `io/terminal.sig` — `is_tty`, `window_size`, raw mode (termios), ANSI cursor/
  screen/colour output on any writer.
  Test: `tests/integration/libsig/io_layers.sig`.
* `collections/` — all take an `allocator` (ring takes a caller buffer instead):
  `vector[T]` (growable array), `hashmap[K,V]` (open addressing, tombstones, 3/4
  load; hash/eq function pointers, ready-made `hashmap_i64` / `hashmap_str`),
  `hashset[K]` (a hashmap of unused bytes), `stack[T]` (over vector), `queue[T]`
  (growable circular deque), `ring[T]` (fixed capacity, overwrite option),
  `tree[K,V]` (AVL ordered map, cmp function pointer, ordered node iteration).
  Elements are copied bytewise. Language notes: a `str` parameter cannot be
  stored through a pointer (escape analysis), so elements are copied with
  `bytes::copy` from `addr[v]`; generic *functions* must be imported selectively
  (`use[vector_new from ...]; vector_new[i64][a]`), generic *stores* can be used
  qualified. Test: `tests/integration/libsig/collections.sig`.
* `sync/` — built on sigIL's `atomic compare_exchange` + `barrier memory` and
  parking (`platform/concurrency/interface`, futex(2) on Linux); every operation is a full barrier (sequentially consistent on
  amd64/arm64/rv64). Everything is `isolated` so `thread::spawn` closures may
  call it; shared objects cross threads as captured i64 addresses
  (`value[addr]`) and are cast back with `bitcast`.
  `atomic` (load/store/cas/exchange/fetch_{add,sub,and,or,xor,max,min}, futex
  wait/wake, `atomic_i64`, `atomic_bool`), `mutex` (3-state futex lock) and
  `condvar`, `rwlock` (writer-preferring, sequence-word waits), `semaphore`,
  `channel[T]` (bounded MPMC; send/recv block, close drains). Test:
  `tests/integration/libsig/sync.sig` (real threads, 3 targets).
  Language notes: `store` is a reserved word (an op cannot be named `store`);
  `isolated @unsafe func` is the spelling for isolated code that needs `bitcast`.

## platform/ (done)

The OS and machine boundary, modelled on musl's `arch/<arch>/` split. See
`platform/README.md`. Selection between targets uses what the language has:
a function with one `@asm` body per target (the compiler picks the body),
which is also how architecture-dependent *constants* are exposed
(`platform/linux/select`). Tables, constants and the repetitive asm are
generated from a musl checkout by `tools/platform/gen_*.sigs` and committed.

* `syscall/` — dynamic-number `syscall0..6` (@asm), 325 generated named
  wrappers (`sys_<name>`), the full errno table, and the classic POSIX calls
  (open, stat, pipe, dup2, fork, poll ...) emulated on top of the `*at`/`*2`/
  clone calls so they exist on arm64 and rv64.
* `linux/` — 4695 shared constants, per-arch deltas and layouts (`abi`),
  `select` (current target's value), `arch` (thread pointer, setjmp-style
  context, sigreturn, icache flush, cpu_relax), `kstat`, `signal`, `auxv`.
* `virtual_memory/` — `mapping` (mmap family, advice, locking, memfd, brk) and
  `region` (reserve/commit/decommit, guard pages, executable memory).
* `atomic/ops` — native atomics with orderings; `sync/atomic` is built on it.

The sigil backend resolves `syscall <name>` from the same musl tables
(`sigma/sigil/syscall_table.inc`, 385 calls). Tests:
`tests/integration/platform/` (syscall, arch, vm, atomic) on all three targets.

Findings worth knowing: a `pure` function with an `@asm` body does not survive
the module interface (.sigi) round trip, so such functions are `isolated`;
`raw`, `base`, `mode`, `set`, `from`, `store`, `size` are reserved words;
qemu-user (the test host) ignores `MAP_32BIT`, accepts unknown `madvise`
advice, and may move a shrinking `mremap`.

## Consolidation of the original flat modules

libsig started as sixteen flat modules (`sys mem io fs net time math vec map
string term thread option result c_abi libdl`). Each now lives in the layer it
belongs to, with its duplicates removed; where a short name is still the
natural import it stays as a small hub that only `export use`s from the
implementation.

| Was | Now | Notes |
|---|---|---|
| `sys` | `platform/syscall/calls`, `posix` | typed wrappers over every syscall; `sys::open` etc. are `posix::open` |
| `mem` | `alloc/heap` | same ownership-typed `malloc` / `free` / `arena`; backed by the general + page allocators (one allocator, not two); `default_allocator[]` for collections |
| `vec` | `collections/vector` | allocator-parameterised (`vector_new[T][a]`) |
| `map` | `collections/stringmap` | still owns copies of its keys and is zero-initialisable; `hashmap_str` for borrowed keys |
| `string` | `collections/text` + `core/strings` | `concat` / `join` / `builder` allocate (text); `len` and the rest are in core |
| `math` | `core/math` | merged with the f64 primitives; one `floor` / `ceil` / `min` / `max` / `PI` / `E` |
| `option`, `result` | `core/option`, `core/result` | moved |
| `term` | `io/terminal` | `read_key` + `KEY_*` joined the raw-mode and ANSI support there |
| `thread` | `sync/thread` + `platform/concurrency/interface` | portable; the Linux backend is `platform/linux/{thread,futex,clone}` (clone shim per-target asm); mutex / condvar are `sync/mutex` (the private futex copies are gone) |
| `c_abi`, `libdl` | `platform/ffi/c_abi`, `libdl` | moved |
| `io` | `io/{fd,stdio,print,reader,writer,buffered,format,terminal}` | `std::io` is a hub; the compiler hook recognises it by its `println` / `readln` exports |
| `fs` | `fs/{error,file,dir,stat}` | hub; `open_dir` now uses the target's `O_DIRECTORY` |
| `net` | `net/{address,socket}` | hub |
| `time` | `time/clock` | hub |

Hubs: `io`, `fs`, `net`, `time`, `thread`. Everything else is imported by its
full path. No library module imports a hub it is itself re-exported from (the
raw `write` / `read` are the leaf `io/fd`), so there are no import cycles.

## fs/ (done)

`fs/` follows Rust's `std::fs` and musl's stdio / unistd (see `fs/README.md`):
`error` (IOError kinds from errno), `file` (OpenOptions, positional I/O, locks,
copy), `stat` (Metadata via statx, permissions / times / owner, statfs), `dir`
(directory streams, create_dir_all, remove_dir_all done descriptor-relative
like Rust, walk), `link` (symlinks, realpath, rename flags, mkstemp, mkfifo),
`path` (libgen + Rust Path accessors + fnmatch), `stream` (musl's FILE: one
buffered implementation over fd / fmemopen / open_memstream backends, also an
io reader and writer). Tests: `tests/integration/fs/` on all three targets.

Language findings: enums are matched, not compared with `==`; function pointers
cannot be compared (a flag marks the descriptor backend instead); `guard` and
`continue` are available for early validation and loop skipping (book 10.6).
A result computed from a `str` argument trips escape analysis (S012) unless it
is rewrapped through a `match` or built from an address and length. A latent
sigil arm64 bug (C083 sized every generic load as 8 bytes) was found by
`fnmatch` and fixed.

## The safety model (safe by interface, low-level by implementation)

`@unsafe` is a memory capability, independent of the effect level
(`pure` / `readonly` / `isolated` / stateful). `isolated @unsafe func` is an
isolated function that may use raw pointers; its body is still checked as
isolated. The unsafe boundary is either a whole `@unsafe` function or a
lexical `@unsafe { }` block (book 5.15), and *calling* an unsafe function is
itself a boundary act (S006 outside one).

Three layers:

1. **Public API: safe.** Typed parameters, ownership (`own`), bounds checks and
   explicit errors. Collections, io, fs, process, time, net, math, heap and
   thread are `func` / `op` with an unsafe block inside where they need raw
   memory. A library author keeps the invariants (store fields are private by
   default, so a `vector`'s buffer cannot be rewritten from outside).
2. **Internal helpers: `private unsafe`.** Raw pointer arithmetic, integer
   address walks and layout code that no other module calls.
3. **Platform boundary: `@unsafe`.** Syscalls, assembly, FFI, kernel structures,
   `core/bytes` / `core/memory`, the `*_at[addr]` synchronization family.

What stays public and unsafe, and why (every such declaration carries a
`// unsafe: <reason>` line, checked by `sigc nit`'s `undocumented-unsafe` lint,
`tools/tasks/unsafe-audit.sigs`):

| Category | Reason |
|---|---|
| raw pointer / integer-address parameters | no provenance or bounds the compiler can use |
| pointer + independent length (`fgets`, `read_bytes`, ...) | the caller keeps them consistent; use the slice forms |
| raw syscalls, mmap/mprotect, FFI, signals | kernel structures and foreign ABIs |
| shared-memory addresses (`atomic::*`, `mutex::lock_at`, `recv_into`) | lifetime and races are the caller's until a shared-reference model exists |
| slot / node handles into a container (`at`, `find`, `get_ptr`, `items`) | valid only until the container changes |

Safe replacements for the common raw spellings: `io::readln[buf[..]]`,
`file::read[fd, buf[..]]`, `net::write[fd, bytes]`, `alloc_slice[T][a, n]` /
`free_slice` (an owned slice), `thread::spawn` returning a private-field
`thread` handle that only `join` accepts.

### Isolated allocation, typed files, shared memory

- **Function pointers carry an effect level.** `isolated func[A] return[R]` is
  a pointer to isolated code: `pure` and `isolated` functions fit it, plain
  functions do not (S007), and isolated code may call through it. The
  `allocator` store's function fields have this type, so every allocator op
  (`alloc`, `resize`, `free`, `realloc`, `alloc_slice`, `free_slice`) is
  `isolated` and spawned threads can allocate. The process heap
  (`heap::default_allocator`) keeps a global and is not isolated; threads use
  the page allocator or an arena over it.
- **`alloc_slice[T]` / `free_slice`** hand out and take back an `own slice[T]`;
  freeing twice or using a slice after freeing it is S017.
- **`fs::file::File`** owns its descriptor (private field). `open_file`,
  `create_file`, `create_new_file`, `open_file_with` return `own File`; `close`
  consumes it. The integer-descriptor functions remain for raw descriptor work.
- **`sync/shared`** is the safe shared-memory model: `Counter` and `IntChan`
  are owned, reference-counted handles whose block address is private. A
  thread gets its own reference with `clone` then `move[...]` into the spawned
  closure; the last `drop` frees the block. Copying a handle into a closure
  is S020, dropping twice is S017. The shared data is reachable only through
  atomic or mutex-guarded operations, so no caller-visible race or dangling
  access exists. The raw address-based primitives (`atomic::*`, `mutex::*_at`,
  `channel.recv_into`) stay `@unsafe` for building new primitives like these.

### Typed interfaces over the address building blocks

- **Allocator.** `alloc[len, align]` returns `own voidptr!AllocError` and
  `free[p, len, align]` consumes it; the integer-address forms are
  `alloc_addr` (returns an address), `resize_addr`, `free_addr` and
  `realloc_addr` (unsafe: an address has no provenance). Collections and the
  libsig allocators are built on the address forms and present typed APIs.
- **Streams and buffered I/O** take slices: `stream.fread[buf, isz]`,
  `fwrite[src, isz]`, `fgets[buf]`, `read_some[buf]`; `bufr.read_bytes /
  read_until / read_line[buf]`, `bufw.write_bytes[src]`. The pointer-plus-length
  forms are `*_addr` and stay unsafe.
- **Tree** iterates by key (`min_key`, `max_key`, `next_key`, `prev_key`,
  `ceil_key`, `get`) instead of node handles; the node-handle ops stay unsafe.

### Shared memory, generically

`std/sync/shared` offers `Counter` (atomic i64), `Shared[T]` (a mutex-guarded
value with `get` / `set_to` / `update[f]`) and `Chan[T]` (a bounded blocking
queue). `T` is any *sendable* type: the constructors `eval
require_sendable(T)`, a compiler intrinsic that is S021 when T holds an
address (pointers, slices, str, closures, unions). A store of integers, an
array of numbers, floats and bools qualify. Handles are `own` with a private
block address and a reference count; threads receive references by `clone` +
`move[...]`. The raw primitives these are built on (`atomic::*`, `mutex::*_at`,
`channel.recv_into`) stay `@unsafe` for building further primitives.

### What is public-unsafe now, and why it cannot be narrower

Container internals (tree nodes, hashmap/stringmap slot handles, `vector.at` /
`items`, stream and buffered address forms, dirent accessors) are
`private unsafe`: callable only inside their module. The public unsafe
declarations that remain form the *platform boundary* layer, which other
modules of the library are built on and which user code reaches only to build
new primitives: `core/bytes` and `core/memory` (raw byte and word access),
`alloc/*` backing allocators and `*_addr` ops, `platform/*` (syscalls, ABI,
kernel structures, mmap), `sync/atomic` and the `*_at[addr]` locks (hardware
atomics and futexes on integer addresses), `io/fd` and the reader/writer
function-pointer layers (`fd_read` and friends), and the pointer-plus-length
`*_addr` forms. Sigma's module system has module-private visibility only, so a
primitive used by several library modules is public; each carries a
`// unsafe:` reason checked by `tools/tasks/unsafe-audit.sigs`. Everything a program
normally uses has a safe form: typed `alloc`/`free`, slices for I/O, `File`,
`Counter` / `Shared[T]` / `Chan[T]`, key-ordered tree access.

### `internal` visibility closes the raw layer

The sync primitives' raw halves (`sync/atomic`, `mutex::*_at`, `rwlock::*_at`,
`semaphore::*_at`, `channel.recv_into / deinit / channel_new`) and the platform
internals (`platform/linux/kstat`, `auxv`, `ffi/c_abi`, `syscall/posix`) are
`internal unsafe`: callable inside package `std`, C040 from user code. User
programs use `atomic_i64` / `atomic_bool`, `mutex`, `rwlock`, `semaphore`,
`Counter`, `Shared[T]`, `Chan[T]`, `File` and the typed `alloc`/`free`. Tests
of the raw layer build with `-C internals`. What stays public unsafe is the
deliberately exposed low-level interface: `core/bytes`, `core/memory`, mapping
and region operations, signals, raw sockets, `io/fd`, and the `*_addr` forms.

Visibility applies to store operations through method syntax too (`t.first_node[]`
is C040 from user code). Container handle ops (tree nodes, hashmap/stringmap
slots, `vector.at` / `items`, dirent accessors) and the `*_addr` building blocks
of the allocator, stream and buffered layers are `internal unsafe`.

### Safe byte access; what is public-unsafe last

`core/bytes` and `core/memory` (raw address access) are `internal unsafe`. Their
safe public counterparts take slices: `core/slices` (`fill`, `copy`, `equal`,
`index_of`, `find`, `compare_bytes`, `is_zero_bytes`, `rfind_byte`) and
`core/endian` (`read_le16/32/64`, `read_be16/32/64`, `write_*`, bounds-checked,
`Err[OutOfBounds]` instead of memory access past the slice). `fs::dir::walk`,
`mkstemp`/`mkdtemp`, `fmemopen`, `setvbuf` and `io::format::view_str` are
internal too.

What remains public `@unsafe` is a short list of operations whose unsafety is
the operation itself, not the representation: executable and permission-changing
memory (`region`), raw sockets with a caller-built `sockaddr`, signal handlers
and contexts, descriptor-level `io/fd` read/write on caller buffers, and the
allocator lifecycle calls (`deinit`, `reset`, `destroy`) that invalidate every
outstanding block. `tools/tasks/unsafe-audit.sigs` lists them with their reasons.

### Locks on typed words

`atomic_u32` is a typed 32-bit atomic cell (safe `isolated` ops: `load`,
`store_to`, `cas`, `exchange`, `fetch_add`, `fetch_sub`, and the futex `wait` /
`wake_n` / `wake_every`), joining `atomic_i64` and `atomic_bool`. `mutex`,
`condvar`, `rwlock`, `semaphore` and `channel` keep their state in `atomic_u32`
fields and run their algorithms on typed pointers to those fields
(`lock_word[addr[deref[self].state]]`), so none of their logic involves an
integer address or an unsafe block. The `*_at[addr]` functions that remain are
one-line conversions (`bitcast` the address to the typed pointer) for sharing a
lock between threads as a captured integer; they are `internal unsafe` and are
used by `std/sync/shared`, `std/sync/thread` and the raw-layer tests.

### Acceptance criterion for the unsafe surface

The plan's end state is enforced mechanically, not by assertion:

1. `sigc nit` (`tools/tasks/nit.sigs`, part of `make test`; book 27.13)
   denies two lints here, set in the repository-root `nit.rules`:
   `public-unsafe`
   fails when a public `@unsafe` declaration is not in that file's
   `[config] public-unsafe` list, or when a listed one disappears from its
   file, and `undocumented-unsafe` when any public or `internal` unsafe
   declaration lacks a `// unsafe: <reason>` line. New raw code must therefore
   be `private`, `internal`, wrapped behind a safe interface, or reviewed into
   the allowlist.
2. The safe interface is exercised by programs with no `@unsafe` at all
   (`libsig/safe_api`, `alloc_typed`, `alloc_owned`, `shared`, `shared_struct`,
   `fs/file_handle`, `fs/stream_slices`, `libsig/endian_slices`), by isolated
   code using the standard library (`isolated_safe_ops`, `isolated_alloc`,
   `isolated_fnptr`), and by negative tests that the raw capabilities stay
   closed (`err_unsafe_call`, `err_unsafe_block_outside`, `err_internal_outside`,
   `err_internal_store_op`, `err_alloc_*`, `err_shared_*`, `err_file_closed`).
3. All suites run on amd64, arm64 and rv64.

### Sockets and descriptors are safe too

`net::bind` / `connect` take an `inet` (the sockaddr_in store), `accept[fd]` /
`accept_from[fd, peer]` return the connection (and fill a typed peer address),
and `io/fd` `read` / `write` take slices. The raw `sockaddr` and
pointer-plus-length forms (`connect_raw`, `bind_raw`, `accept_raw`,
`fd::read_addr` / `write_addr`) are `internal unsafe`, for other address
families and for the io layers. `tests/integration/frontend/std_net` runs a TCP
round trip with no `@unsafe`.

### Field visibility makes handles unforgeable; regions are safe

A store field can be `private` or `internal` (book 18.7); reading it, writing it or
naming it in `Store[field = v]` from outside is C040. The handle types mark
their address `private` (`Counter`, `Shared`, `Chan` `blk`, `File.fd`,
`thread.block`), so `Counter[blk = 4096]` or `f.fd` in user code is rejected
(`err_handle_forge`, `err_handle_peek`). Memory regions use it too: `region`'s
start and length are `internal`, `commit` / `decommit` are bounds-checked
against the region, `region_reserve` / `region_guarded` return an `own region`,
and `release` / `release_guarded` consume it. Reading or writing the memory is
still by address, which needs unsafe; only `protect` (arbitrary permissions),
`make_executable`, `make_writable` and `region_for_code` remain public unsafe.

### Signals

`signal::set_handler[sig, handler, flags, mask]` takes an `isolated func[i64]`
handler: it can touch no mutable global and call only isolated code, so an
asynchronous delivery cannot race with the program's state, and the call is
safe. `set_default`, `set_ignore`, `set_mask[how, sigs]`, `pending[]` and
`disable_alt_stack` are safe too. A handler that uses globals needs
`set_handler_unchecked`; one that receives the raw siginfo or context
(`set_info_handler`, `context_pc`, `context_sp`) and the alternate-stack setup
(`set_alt_stack`, which takes a stack address) stay unsafe.

### Allocator teardown that cannot dangle

`general`, `pool` and `slab` count the blocks they have handed out. Their
`deinit` is safe: with no block outstanding it returns every chunk to the
parent; with blocks still live it releases nothing and returns the count (a
leak is reported, a dangling block is impossible). `deinit_force` (package-
internal, unsafe) is the unconditional teardown the allocators' own tests use.
`pool.create` / `destroy` trade raw item addresses, and the bump allocators'
`arena` / `fixed` `reset` / `deinit` exist to free many blocks at once, so those
stay unsafe; `heap::arena` (a region store) is the checked bulk-free path.

### Bump allocators and pools are checked too

`arena` and `fixed` count outstanding blocks (incremented on `alloc`,
decremented on `free`, which otherwise releases nothing). Their `reset` and
`deinit` act only when the count is zero; with blocks live they change nothing
and return the count, so freed memory is never reused under a live block.
`pool.create` returns an `own voidptr` and `destroy` consumes it and ignores a
pointer that is not on an item boundary of one of the pool's chunks. The old
unconditional operations are `deinit_force` / `reset_force` and the `*_addr`
forms (package-internal). Whole-arena release without a per-block count is
`heap::arena`, the region store, whose allocations the compiler roots to the
arena binding.

`region.protect` is safe: bounds-checked against the region and limited to
read/write bits (no execute); `protect_unchecked` (any bits) is package-internal.
The only public unsafe region operations left are the executable-code ones
(`make_executable`, `make_writable`, `region_for_code`).

### Typed signal handlers

An info handler gets typed views: `set_info_handler[sig, h, flags, mask]` takes
`isolated func[i64, ptr[siginfo], ptr[ucontext]]`; `si_signo`, `si_code`,
`si_value`, `context_pc` and `context_sp` read them safely (the stores are
sized so every read is in bounds). `enable_alt_stack[bytes]` allocates an
alternate signal stack and keeps it for the thread's life, so the stack cannot
be unmapped under a running handler. The raw forms (`set_info_handler_raw`,
`context_*_at`, `set_alt_stack`) are package-internal. The one signal call that
stays public unsafe is `set_handler_unchecked`, a handler of any effect level
that may race with the code it interrupts.

### Sync stores close the last signal gap

`store[sync]` (book 17.9.1) marks a store of atomic cells (`atomic_i64`,
`atomic_u32`, `atomic_bool`: private field, atomic operations only). A global of
such a type is usable from `isolated` code, so an isolated signal handler can
count or flag through `hits.add[1]` with no race and no unsafe
(`platform/signal_counter`). `set_handler_unchecked` is gone from the public
surface; its replacement `set_handler_raw` is package-internal, used only by the
raw-layer tests. The public unsafe declarations left are the executable-code
operations of `region`.
