# Programs

A program is one or more `.sig` files. The file that holds `func main` is the
root module.

## Syntax

```text
program   := { use | declaration }
main      := "func" "main" "[" "]" [ "return" "[" type "]" ] block
```

```sigma run title="Exit status"
use[std::io];

func main[] return[i64] {
    io::print["bad input\n"];
    return 3;
}
```

```text expect=3
bad input
```

## Forms of `main`

| Signature | Exit status |
|---|---|
| `func main[]` | 0 |
| `func main[] return[i64]` | the returned value |
| `func main[] return[i64!E]` | the `Ok` value, or 1 after reporting the error |
| `@unsafe func main[argc: i64, argv: rawptr[cstr]] return[i64]` | the returned value |

The last form receives the C argument vector. In other programs use
`std::process::args`: `args::count[]` and `args::get[i]`. Index 0 is the
program name.

## Order of execution

1. The top-level initializers of imported modules run, dependencies first.
   Each module initializes once.
2. The initializers of the root module run, in the order of declaration.
3. `main` runs.
4. The process exits with the status of `main`.

A `const` is computed by the compiler and is not part of this order. Nothing
runs after `main`: buffered output that was not flushed is lost. To add code
around `main`, see [Hooks and timelines](timeline.md).

## Exit status

| Path | Status |
|---|---|
| `main` returns `v` | the low eight bits of `v` |
| an error leaves `main` | 1 |
| `halt;` | 1 |
| a runtime trap | its own status, below |
| a signal | the shell shows 128 + the signal number |

| Trap | Cause | Status |
|---|---|---|
| R001 | index out of range | 1 |
| R003 | the wrong member of a union | 3 |
| R009 | division by zero | 9 |
| R010 | arithmetic overflow | 10 |
| R011 | a failed contract | 11 |
| R012 | `panic` | 12 |
| R013 | a cast to a type the value does not fit | 13 |

A trap prints its message and place to standard error. `halt` and traps do
not run defers.

> **Lowering.** `main` becomes `@main` in sigIL, called by `_start` in the
> runtime. `io::print` writes to descriptor 1 at once; use
> [`std::io::buffered`](../std/io.md) for a buffer.
