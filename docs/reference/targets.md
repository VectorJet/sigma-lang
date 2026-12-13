# Targets

A target is a triple: architecture, platform, and ABI. The hosted targets run
Linux. The freestanding target runs on the Game Boy Advance.

## Table

| Target | Triple | ABI | Status |
|---|---|---|---|
| x86-64 Linux | `x86_64-linux-gnu` | System V AMD64 | supported, primary |
| AArch64 Linux | `aarch64-linux-gnu` | AAPCS64 | supported |
| RISC-V 64 Linux | `riscv64-linux-gnu` | LP64D | in progress, in CI |
| ARMv4T / GBA | `arm-none-eabi` | AAPCS32 | freestanding, ROM builds tested |
| macOS x86-64 | `x86_64-apple-darwin` | System V Darwin | backend ABI work only |
| macOS AArch64 | `aarch64-apple-darwin` | AAPCS64 Apple | backend ABI work only |
| Windows x86-64 | `x86_64-windows-msvc` | Microsoft x64 | planned |

## Rules

- `-t arm64` and `-t aarch64` both select AArch64. `-t x86_64`, `-t riscv64`,
  and `-t arm32` select the others.
- A full triple sets the platform as well: `-t aarch64-linux-gnu`.
- `SIGMA.toml` holds the default: `[sigma] target = "..."`.
- The pointer width follows the target: 8 bytes on the 64-bit hosted
  targets, 4 bytes on arm32. A `usize`-like value is written `u64` or `u32`
  explicitly, or computed with `@widthOf`.
- Sigma uses the target's C ABI on every call: System V on amd64, AAPCS64
  on arm64, LP64D on rv64. A C boundary needs no marshalling layer.
- The GBA target is freestanding: no operating system, no `main` from a
  runtime, and a ROM image instead of an ELF executable.
- The backend's assembly syntax is the target's: AT&T-free Intel syntax for
  x86-64 in this repository's output, and standard assembler syntax for the
  others.
- `@asm` bodies are target-specific. `@sigil` bodies are portable.

> **Lowering.** The same sigIL reaches every backend. Register allocation,
> calling convention, and instruction selection are per target. A program
> that only uses `std::platform` through its interfaces builds for every
> hosted target.

## Pointer and word sizes

| Target | Pointer | `i64` | Alignment |
|---|---|---|---|
| `x86_64-linux-gnu` | 8 | 8 | 8 |
| `aarch64-linux-gnu` | 8 | 8 | 8 |
| `riscv64-linux-gnu` | 8 | 8 | 8 |
| `arm-none-eabi` | 4 | 8 (two words) | 4 |

A type that depends on the target writes the width out: `u64` for a word on
the hosted targets, `u32` for arm32, or `@widthOf[ptr[u8]]` when the source
must adapt. There is no single `usize` spelling.

## Feature matrix

| Feature | amd64 | arm64 | rv64 | arm32/GBA |
|---|---|---|---|---|
| hosted Linux | yes | yes | yes | no |
| threads | yes | yes | yes | no |
| atomics | yes | yes | yes | no |
| SIMD | SSE/AVX | NEON | scalar | no |
| hardware float | yes | yes | yes | no (soft only) |
| 128-bit integers | yes | yes | yes | helper calls |

A test that needs a feature states it in a `// targets:` line, and a build
that needs one selects a target that has it.

## The freestanding target

The GBA target has no operating system:

- There is no `_start` from a runtime and no `main` called by a kernel. The
  ROM entry runs the program's start code.
- The output is a ROM image, not an ELF executable. `sigld` writes it.
- Allocation needs a heap the program provides; there is no `mmap`.
- I/O is memory-mapped registers, reached through `std::platform::gba`.
- A hosted-only module (`std::fs`, `std::net`) does not build for it.

The target is selected with `-t arm-none-eabi` or with a build target whose
`arch` is `arm32` and whose `os` is `baremetal`.
