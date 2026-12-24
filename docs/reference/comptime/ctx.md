# Compile-time context

`@ctx[]` asks the compiler about the build and the code being checked. Each
field is a compile-time value and is not retained in the program at run
time.

## Syntax

```text
ctx-field := "@ctx" "[" "]" "." name
```

## Fields

The compiler answers these fields.

| Field | Type | Value |
|---|---|---|
| `target` | `str` | `"amd64"`, `"arm64"`, `"rv64"`, or `"arm32"` |
| `ptr_bytes` | `i64` | pointer size on the target |
| `is_32bit` | `bool` | pointers are 4 bytes |
| `opt` | `str` | `"0"`, `"1"`, `"2"`, `"s"`, or `""` for the default |
| `debug` | `bool` | the build has debug information (`-g`) |
| `freestanding` | `bool` | the build uses `--freestanding` |
| `no_runtime` | `bool` | the build uses `--runtime none` |
| `where` | `str` | the construct being checked, such as `"the function 'main'"`, or `""` |
| `injected` | `bool` | this code came from a generator, a `@comptime` block, or `derive` |
| `injected_by` | `str` | who injected it and where, or `""` |
| `symbol` | `str` | the symbol code generation will give the function being checked |

The backend and the C compiler answer these fields.

| Field | Type | Value |
|---|---|---|
| `gprs`, `fprs` | `i64` | general-purpose and floating-point registers on the target |
| `csel` | `bool` | the target has a conditional select |
| `c_int_bytes`, `c_long_bytes`, `c_ptr_bytes` | `i64` | `sizeof` of `int`, `long`, and a pointer in C |
| `c_char_signed` | `bool` | plain `char` is signed in C on the target |

The linker answers `link_image_bytes`: the bytes the loaded image spanned at
its last link, or `0` before the first link.

## Example

The fields fold where they are written. This program prints the pointer size
and the context of its `main`:

```sigma run title="Reading the compile-time context"
use[std::io];

const PTR: i64 = @ctx[].ptr_bytes;

func main[] {
    io::print[PTR, " ", @ctx[].is_32bit, " ", @ctx[].where == "the function 'main'", " ", @ctx[].injected, "\n"];
}
```

```text expect=0
8 false true false
```

A generator can ask who injected its output:

```sigma compile
@comptime func origin[] return[expr] {
    return @ast { @ctx[].injected_by };
}

func main[] {
    expr by: str = origin[];
    if[by.len == 0] { return; };
}
```

## Rules

- Every field is a compile-time value. The field is folded at the place it is
  read; it does not read a runtime variable.
- A field the compiler does not know is C029.
- The backend, the C compiler, and the linker answer fields they own. If a
  tool cannot answer, the field is D051. The answer is available before that
  tool has run.
- `symbol` is the name code generation will use. It is not a link-time
  address.
- `injected_by` names the generator or block that made the expression. A
  diagnostic at that expression carries the same text as a note.
- `link_image_bytes` is a prediction from the previous link. A module that
  reads a `link_*` field is not taken from the module cache. If a relocation
  makes the prediction wrong, the build compiles again without link context.
  `SIGMA_LINK_CTX=0` turns link context off.
- `@ctx[]` is the immediate form of a compiler event. See
  [Metaprogramming](metaprogramming.md).

> **Lowering.** Each field becomes a constant or a string literal before
> sigIL is built. No `@ctx[]` expression survives in the program.
