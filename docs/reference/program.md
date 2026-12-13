# Programs

A program is one or more `.sig` files. The file that holds `func main` is the
root module. `main` takes no parameters and returns `i64` or nothing. Its
return value is the process exit status.

## Syntax

```text
program   := { use | declaration }
main      := "func" "main" "[" "]" [ "return" "[" "i64" "]" ] block
use       := "use" "[" module-path [ "from" path ] "]"
```

## Rules

- `use[std::io]` imports a module. Names are called with `::` (`io::print`).
- `main` runs after every module initializer has run.
- A returned `i64` is the exit status: `0` is success, any other value is a
  failure. A `main` with no return type exits with `0`.
- Standard output is `io::print`. It takes any number of values and writes
  them in order.
- `halt;` stops the process immediately with status `1`.

## Example

```sigma run title="Hello, sigma"
use[std::io];

func main[] return[i64] {
    io::print["hello, sigma\n"];
    return 0;
}
```

```text expect=0
hello, sigma
```

The exit status is part of the contract:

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

> **Lowering.** `main` becomes `@main` in sigIL and `_start` in the runtime.
> The returned `i64` goes to the `exit` syscall. `io::print` writes to file
> descriptor 1 with one `write` syscall per call; there is no buffered stream
> unless you use `io::buffered`.

## Entry signatures

`main` has three accepted forms:

| Signature | Use |
|---|---|
| `func main[]` | exit status 0 |
| `func main[] return[i64]` | the returned value is the exit status |
| `@unsafe func main[argc: i64, argv: rawptr[cstr]] return[i64]` | the process arguments |

The argument form is unsafe because `argv` is a raw pointer to the process
argument vector. Read element `i` as a `cstr` after checking `i < argc`. The
arguments include the program name at index 0.

## Initialization order

1. The runtime's `_start` runs.
2. Imported modules' top-level initializers run, dependencies first.
3. The root module's initializers run, in declaration order.
4. `main` runs.
5. `main`'s return value goes to the `exit` syscall.

An imported module initializes once, even if several modules import it. A
`const` is not initialized at run time; its value was written into the
module interface. A `halt;` during initialization ends the process before
`main` runs.

## Termination

- `return` from `main` exits normally with its value.
- `halt;` exits with status 1 immediately, without running defers.
- A runtime trap (R001 bounds, R009 divide by zero, R010 overflow) exits with
the runtime's trap status.
- A panic from `std::zork` reports the failure and exits through the same
  path. There is no stack unwinding.

## Exit status

| Path | Status |
|---|---|
| `main[]` returns | 0 |
| `main[] return[i64]` returns `v` | `v & 0xFF` as the process sees it |
| `halt;` | 1 |
| a runtime trap | the trap status (9 for the common traps) |
| a signal | 128 + the signal number |

The shell sees the low eight bits of the value. `main[] return[256]` is
status 0, and `return[3]` is status 3.

## Arguments

- `main[]` takes no arguments. The process arguments are available through
  `std::process::args`: `args::count[]` and `args::get[i]` return the count
  and one argument as a `str`.
- `main[argc, argv]` takes the C form under `@unsafe`: `argc: i64` and
  `argv: rawptr[cstr]`. Index 0 is the program name.
- `argv` entries are C strings; the storage belongs to the process. Use
  `args::get[i]` when a `str` is enough.
- A missing argument is not an error at the language level. The program
  checks `argc` or `args::count[]`.

## Startup and teardown

- `_start` runs before any Sigma code. It sets up the stack and calls the
  module initializers.
- Initializers run once, dependencies first, then the root module's, in
  declaration order.
- After `main` returns, the exit syscall runs. There is no runtime teardown:
  no destructor pass, no flush of an unflushed buffer.
- A `defer` in `main` runs before the return value is used, because it runs
  at the end of `main`'s scope.
- `halt` ends the process immediately; it runs no defers.
