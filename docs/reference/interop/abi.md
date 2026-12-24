# ABI

Sigma uses the C ABI of its target: System V AMD64 on x86-64, AAPCS64 on
AArch64, LP64D on RISC-V 64. A Sigma function and a C function with the same
signature are interchangeable.

## Registers

| Target | Integer and pointer arguments | Float arguments | Result |
|---|---|---|---|
| x86-64 | `rdi` `rsi` `rdx` `rcx` `r8` `r9` | `xmm0`-`xmm7` | `rax`, `xmm0` |
| AArch64 | `x0`-`x7` | `v0`-`v7` | `x0`, `v0` |
| RISC-V 64 | `a0`-`a7` | `fa0`-`fa7` | `a0`, `fa0` |
| ARMv4T | `r0`-`r3` | soft-float only | `r0` |

The stack is 16-byte aligned at a call on the 64-bit targets. The caller
saves nothing beyond its own live values; the callee preserves the
ABI's callee-saved registers.

## Values

| Value | Passing |
|---|---|
| integer, pointer, `bool` | one register; `bool` is 1 byte, widened at the call |
| `f32`, `f64` | one vector register |
| `str`, `slice[T]` | two words: address, length |
| `complex` | two `f64` words |
| array | by reference: a pointer to the first element (W012) |
| store ≤ 16 bytes | in registers, by value |
| store > 16 bytes | the caller copies it and passes a hidden pointer |
| large return | the caller passes a hidden result pointer (sret) |
| closure | two words: code, environment |

## Rules

- An array argument decays to a pointer. The callee cannot change the
  caller's length; pass a `slice[T]` when the length matters.
- A large store argument is copied. Changes inside the callee do not reach
  the caller's value.
- A `func[...]` value is one code address and is ABI-compatible with a C
  function pointer. A closure is `{ code, env }`; the environment is passed
  as a hidden first argument in the integer register sequence.
- A C variadic is reachable only through a `foreign` declaration. A Sigma
  function is never variadic. `io::print` only looks variadic because the
  compiler lowers it.
- `export func` makes a Sigma function callable from C with this ABI.
  `#[foreign("C")]` imports a C function with the same convention.
- A struct imported from a C header keeps C layout, so it crosses the
  boundary by the same rules. `store[union]` and `store[enum, W]` match the C
  union and enum.
- There is no name mangling at the C boundary. A Sigma symbol that is
  exported uses its source name.

## Example

```sigma compile
use[std::io];

export func add[a: i64, b: i64] return[i64] {
    return a + b;
}

#[unsafe_ffi]
func main[] {
    io::print[add[2, 3], "\n"];
}
```

> **Lowering.** The backend classifies each argument by these rules, then
> assigns registers. A by-value store is copied to a temporary and its
> address is passed. A large return writes through the hidden pointer in
> `rdi` (x86-64) or `x8` (AArch64).

## A call with many arguments

Arguments beyond the register list go on the stack, in order. The callee
finds them at positive offsets from the frame pointer.

```sigma run
use[std::io];

func sum8[
    a: i64,
    b: i64,
    c: i64,
    d: i64,
    e: i64,
    f: i64,
    g: i64,
    h: i64,
] return[i64] {
    return a + b + c + d + e + f + g + h;
}

func main[] {
    io::print[sum8[1, 2, 3, 4, 5, 6, 7, 8], "\n"];
}
```

```text expect=0
36
```

- x86-64 has six integer argument registers, so the seventh and eighth
  arguments are on the stack. AArch64 has eight and passes all eight in
  registers; the same source works on both.
- Float arguments use the vector registers and do not consume integer
  argument slots on x86-64. On AArch64 the two sequences are also separate.
- A call with more arguments than a fixed table has no arity limit. The
  compiler emits the stores and loads for the stack part.
- A struct argument that does not fit in registers is passed by pointer, and
  its copy lives in the caller's frame.
