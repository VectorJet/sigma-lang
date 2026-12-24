# Assembly

The body of a function or op may be written in the target's assembly
language. The assembly replaces the whole body; Sigma does not support
inline assembly mixed with statements.

## Syntax

```text
asm-body := "=" "@asm" target "{" { asm-line } "}"
sigil-body := "=" "@sigil" "{" { sigil-line } "}"
target   := "x86_64" | "aarch64" | "riscv64" | "arm32"
```

## Rules

- An `@asm` body belongs to one target. A function with an `@asm` body is
  compiled only for that target. Use `@sigil` for target-independent sigIL.
- The body is raw assembly text. It is not parsed by the Sigma parser, so a
  brace in a comment does not end the body.
- Arguments arrive in the target's ABI registers. For a store op, `self`
  takes the first argument register; the other arguments shift by one.
- The return value is in the target's result register (`rax`, `x0`, `a0`).
- An `@asm` body bypasses the checker's effects. It is an unsafe construct;
  put it in a store op or mark the function `isolated`.
- `@sigil` bodies are checked against the sigIL type system and are portable;
  prefer them when the operation is expressible in sigIL.

## Example

The body is only type-checked here; it is target-specific.

```sigma compile
isolated func seven[] return[i64] = @asm x86_64 {
    mov rax, 7
};
```

> **Lowering.** The body is copied to the assembly output at the function's
> label. On x86-64 the System V ABI applies (rdi, rsi, rdx, rcx, r8, r9);
> on AArch64, x0 through x7. The backend adds no prologue or epilogue around
> a raw body.

## Choosing the body form

| Form | Portable | Checked | Use |
|---|---|---|---|
| `@asm` | no | no | one instruction sequence for one target |
| `@sigil` | yes | against sigIL types | an operation expressible in sigIL |
| `externc` body | no | C compiler | C code that must compile as C |

- Use `@sigil` when the operation can be written in sigIL; it builds for
  every backend.
- `@asm` should be used only where a specific instruction is required: a system call,
  a special register, or an instruction with no sigIL form.
- Use `internc` for C source that must be compiled by a C compiler; it is
  not an assembly body.

## Body rules

- The body is not parsed as Sigma. A `{` or `}` inside a comment does not
  end it, but the closing brace of the body must be on its own line.
- The assembler is the target's. x86-64 output uses Intel syntax in this
  repository; AArch64 and RISC-V use their standard syntax.
- The ABI applies: integer arguments in the parameter registers, float
  arguments in vector registers, result in the result register. A store op's
  `self` takes the first argument slot.
- There is no automatic prologue, no stack alignment, and no callee-save
  handling. A body that needs stack space or a preserved register must do it
  itself.
- A body cannot refer to Sigma locals or globals by name. Addresses must be
  passed as arguments or named as symbols.
- A function with an `@asm` body is compiled only for its named target. A
  program that builds for another target reports the mismatch at compile
  time.
- A test that uses `@asm` names its target in a `// targets:` line.
