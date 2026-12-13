# Dynamic linking and sigil object-output work plan

Branch: `sigma-linker-objects` (created from `sigma-simd` at `c276622`)

## Baseline findings

- The Raylib examples in commit `01c2f38` were **not** linked by sigld. They were emitted as assembly by sigil and linked manually with the host `cc`.
- sigld already has an ELF dynamic executable implementation. `-dynamic` reads shared objects, tracks imported symbols, emits `.interp`, `.dynsym`, `.dynstr`, `.hash`, `.dynamic`, GLOB_DAT relocations and COPY relocations.
- `tools/tasks/sigld.sigs` passes after building `build/sigil` first. Dynamic libc and COPY-relocation tests already cover amd64, arm64 and rv64.
- sigil already has an assembler-backed object-output mode (`--assembler`): it emits GAS, invokes the selected target assembler, and writes the `.o`. The sigc driver and module scheduler bypassed this facility and separately invoked the target C compiler with `-c`.
- sigil has no in-process target instruction encoder / ELF ET_REL writer. That is distinct from the assembler-backed object-output mode and is not silently treated as implemented here.
- The clean worktree's first `tools/tasks/sigld.sigs` attempt exposed a build-order issue: `build/sigld` can trigger `build/sigc` before `build/sigil` exists. Building `build/sigil` first makes the test target pass.

## End state

A user can build a dynamically linked Sigma program through the toolchain:

```sh
sigc examples/c-interop/raylib_header.sig --dynamic -L "$RAYLIB/lib" -l raylib \
  --rpath "$RAYLIB/lib" -o build/raylib-header
```

The pipeline is: Sigma frontend -> sigIL -> sigil assembly and ET_REL object output (using the selected target assembler) -> sigld -> ELF executable. The compiler driver no longer invokes a separate `gcc -c` step, and sigld performs the executable link. Static linking remains the default. The assembly sidecar is retained for module caching and `--keep`.

The object format is the target assembler's ELF ET_REL for the Linux targets supported by sigld: amd64, arm64, rv64 and arm32. Apple/Mach-O targets are not part of this path.

**Explicit boundary:** object creation is now owned by sigil, but instruction encoding still happens in the target assembler subprocess. A truly in-process ELF object writer requires machine encoders and relocation emitters for every supported backend; it remains a separate follow-up rather than being claimed by this integration.

## Work sequence

### 0. Preserve and characterize the baseline

- Keep the existing `sigma-simd` worktree untouched.
- Keep static and static-PIE behavior unchanged.
- Record current sigld dynamic behavior and use the existing multi-target tests as a regression floor.

### 1. Harden the sigld dynamic executable interface

- Keep the existing `-dynamic` implementation and harden it against ordinary third-party DSOs, not just libc.
- Support explicit library search paths, `DT_RUNPATH`, and an optional interpreter.
- Verify symbol resolution, SONAME/DT_NEEDED selection, relocation coverage and failure diagnostics for imported functions and data.
- Preserve current load-time binding behavior unless a test demonstrates a correctness issue.

### 2. Wire dynamic linking through sigc

- Add opt-in `--dynamic`; preserve static linking as the default.
- Pass library directories, `-l` inputs, runtime paths and an optional interpreter to sigld.
- Select dynamic CRT objects (`crt1.o`, `crti.o`, `crtbegin.o`, `crtend.o`, `crtn.o`) and shared libc/toolchain libraries in dynamic mode; do not reuse the static `crtbeginT.o`/archive sequence.
- Carry the mode through single-file and module/unit link paths.
- Retain static-glibc, static-PIE and freestanding routes without behavioral changes.

### 3. Make sigil the object-output boundary

- Extend sigil's existing `--assembler` object mode to retain its assembly output and accept an appended assembly fragment (raw `@asm` and provenance).
- Have both single-file compilation and module/unit compilation ask sigil for `.o` directly.
- Keep `.s` sidecars available for module caching, debugging and `--keep`.
- Remove the separate `gcc -c` assembly step from the normal sigc pipeline.
- Keep assembly-only output available for diagnostics and development.
- Emit valid assembler-produced ET_REL objects with all existing function/data sections, symbols, relocations, debug data and target directives preserved.

### 4. End-to-end dynamic Raylib proof

- Build the header-import example through sigc, passing Raylib's library directory, `-lraylib` and RUNPATH.
- Inspect ELF headers, relocations, interpreter and dynamic section; verify Raylib and its transitive dependencies resolve.
- Run under Xvfb and confirm clean window/resource shutdown.
- Keep the existing dlopen example as a separate FFI case; do not add either example to the default Makefile/test harness unless explicitly requested.

### 5. Future work: in-process ELF object writer

- Add target instruction encoders and relocation records at the backend emission boundary, without routing object mode through an external assembler.
- Write ELF ET_REL files with target machine/class/endianness, section headers, symbols and REL/RELA relocations for amd64, arm64, rv64 and arm32.
- Preserve per-function sections, data/string/alignment directives, weak/global/local symbols, zero-fill sections, provenance and debug information.
- Diagnose unsupported constructs instead of silently dropping them. Do not claim Apple/Mach-O support.

## Gates

- Existing gates: `tools/tasks/sigld.sigs`, sigil suites on amd64/arm64/rv64/arm32, static glibc, static PIE, and existing frontend/build tests.
- Object-output gates: inspect ELF headers/sections/symbols/relocations; link through sigld; compare behavior with the previous assembly-plus-assembler route.
- Dynamic gates: libc and non-libc DSOs, imports of functions and data, SONAME handling, RUNPATH, and native/qemu execution.
- Final integration gate: Raylib header example builds through sigc + sigil object output + sigld and runs under Xvfb without `gcc -c` or a system executable linker in the compiler pipeline.

## Merge protocol

- Commit coherent milestones on `sigma-linker-objects`.
- Run focused gates after each milestone and the complete relevant gates before merge.
- Merge the completed branch back into `sigma-simd`; do not push unless asked.
- Leave unrelated worktrees and pre-existing untracked files untouched.
