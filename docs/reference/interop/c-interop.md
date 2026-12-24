# C interop

Sigma imports C declarations directly, without a binding generator or a
wrapper layer. A `foreign "C"` block declares what exists; an `internc` block
compiles C source into the same program.

## Syntax

```text
foreign   := "foreign" '"C"' "{" { func-decl } "}"
func-decl := "func" name "[" [ param { "," param } ] "]" [ "return" "[" type "]" ] ";"
internc   := "internc" "{" C-source "}"
header    := "use" "header" string [ "as" name ] ";"
marker    := "#[" "foreign" "(" '"C"' ")" "]" | "#[" "unsafe_ffi" "]"
```

## Rules

- A `foreign "C"` function has no body in Sigma. The linker resolves it
  against a C library or an `internc` block.
- `internc` compiles its C with sigcc inside the same build. A `static` C
  function stays private to the block; a non-static one is a normal callable.
- `use header "path.h" as c` imports a header's types, constants, and
  functions into the namespace `c`, with C layout and C enumerator values.
- `#[unsafe_ffi]` marks a Sigma function that calls foreign code. The unsafe
  boundary is visible at the caller.
- `cstr` is a null-terminated pointer for C. `str` is `{ data, len }` and does
  not add a terminator. `data` is a `ptr[u8]`; pass `s.data` and `s.len`
  separately when the C side takes both.
- C `struct`, `union`, and `enum` declarations keep their C size, alignment,
  and enumerator values. `store[union]` and `store[enum, W]` are the Sigma
  spellings for the same layout.
- A C variadic (`...`) is allowed in a `foreign` declaration. Sigma passes
  the arguments with the C ABI.

## Example

This fragment declares a C function and wraps it.

```sigma compile
use[std::io];

foreign "C" {
    func strlen[s: cstr] return[u64];
}

#[unsafe_ffi]
func text_len[s: cstr] return[u64] {
    return strlen[s];
}
```

C compiled in the same program needs no library:

```sigma run title="Inline C with internc"
use[std::io];

internc {
    long answer(int a, int b) { return (long)a * b; }
}

func main[] {
    io::print[answer[6, 7], "\n"];
}
```

```text expect=0
42
```

> **Lowering.** A foreign call is an ordinary sigIL `call` to an external
> symbol; the linker resolves it. `internc` source is compiled to sigIL by
> sigcc and linked with the Sigma modules. Sigma uses the C ABI on every
> call, so `export func` and a direct Sigma call need no marshalling layer.
