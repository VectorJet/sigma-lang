# sigcc

Sigma's C compiler (book 26.4.2): C in, sigIL text or ELF object out. It is derived from
Rui Ueyama's [chibicc](https://github.com/rui314/chibicc) (MIT, see LICENSE),
with the x86-64 and LLVM backends removed. `sigil_backend.c` is the only code
generator; `build/sigil` lowers its output to amd64, arm64 or rv64. `-S`
keeps the generated sigIL text, while `-c` sends it through sigil's built-in
Linux ELF assembler and writes an ET_REL object without invoking GNU as.

    build/sigcc [-S | -c] [--sigil-target=amd64|arm64|rv64] [--sigil-prefix=P] [-Idir] [-Dname] -o out.sigil|out.o in.c

`-E` and `-M*` still work as preprocessor modes. Built by the top-level
`make` (`build/sigcc`); tested by `tools/tasks/sigcc.sigs`.

## Objects, PIC and thread-locals

With `-c`, sigcc also forwards these options to sigil:
- `-g` (DWARF line tables and `.eh_frame`).
- `-O<n>`.
- `-fpie`/`-fPIE` (`--pic`) and `-fpic`/`-fPIC` (`--pic=shared`).

Position-independent objects reach data and functions that another object
defines through the GOT, and call them with PLT relocations. Symbols this
object defines are still addressed PC-relative.

C thread-locals (`_Thread_local`, `__thread`) are supported:
- **Without either flag:** local-exec TLS.
- **`-fPIE` (executables):** local-exec for thread-locals this object
  defines; initial-exec (the offset comes from the GOT) for the others.
- **`-fPIC` (shared libraries):** general-dynamic for all of them, which
  is the only model valid in a library loaded at any time. Each access
  calls a local stub around `__tls_get_addr`.

The objects link with sigld or GNU ld in these forms:
- statically;
- as a static PIE (`-static-pie`);
- dynamically against `libc.so`;
- `-fPIC` objects into a shared library (`sigld -shared`). The library
  then loads into programs linked by either linker.

C statics and string literals are emitted as `static data` (local
symbols). Two objects can therefore use the same static names without
`--sigil-prefix`.

`tests/integration/sigcc-pic` (run by `tools/tasks/sigcc.sigs`) links a
two-object program with thread-locals, data and a function pointer on
amd64, arm64 and rv64, in each of those modes. It also covers a shared
library made by `sigld -shared`, `sigc --shared` and `sigc --pie`.

## Same file names as sigil

`sigcc/` and `sigil/` both have `parse.c`, `main.c` and `inline.c`. They
share no code:

| file | `sigcc/` (from chibicc) | `sigil/` (from QBE) |
|---|---|---|
| `parse.c` | recursive-descent C parser to AST | sigIL text parser to IR |
| `main.c` | C compiler driver (cpp, cc, as, ld steps) | sigil driver: per-function passes, emit, objects |
| `inline.c` | AST-level inlining inside one C translation unit | IR-level inlining of earlier functions and cross-module `.inl` bodies |

sigcc emits sigIL and runs sigil, so a C call can be inlined by both: first
in the AST here, then in sigil's IR.
