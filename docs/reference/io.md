# I/O

`std::io` is the hosted I/O module. `io::print` writes values in order;
`io::println` takes one slice and adds a newline; `io::eprint` writes to
standard error. A descriptor is a number; a writer is a value.

## Surface

| Name | Signature shape | Effect |
|---|---|---|
| `io::print` | `io::print[a, b, ...]` | writes each value to descriptor 1 |
| `io::println` | `io::println[slice[any]]` | writes the slice, then `\n` |
| `io::eprint` | `io::eprint[slice[any]]` | writes to descriptor 2 |
| `io::out` | `io::out[v]` | writes one value, no newline |
| `io::write` | `io::write[fd, bytes]` | writes a slice to a descriptor |
| `io::read` | `io::read[fd, buf]` | fills a `mut slice[u8]` |
| `io::readln` | `io::readln[buf]` | reads one line into a `mut slice[u8]` |
| `io::buf_writer` | over a writer | buffers writes |
| `io::buf_reader` | over a reader | buffers reads |

## Rules

- `io::print` takes any number of values. The compiler lowers it to one
  `io::out` per argument, in order. It is not a Sigma variadic function.
- `io::println` takes one `slice[any]`, so its argument is double-bracketed:
  `io::println[["text ", 42]]`. It adds one newline.
- `io::print` does not add a newline. Write `"\n"` explicitly.
- An integer prints in decimal. A `u8` prints as a number, not as a byte of
  text. A `char` prints as its scalar value.
- `str` writes its bytes. `cstr` needs a length or a `str`; `print` does not
  scan for a terminator.
- Descriptor 0 is input, 1 is output, 2 is error. The constants
  `STDIN_FILENO`, `STDOUT_FILENO`, and `STDERR_FILENO` name them.
- A write may be partial. `io::write_all` loops; `io::write` reports what it
  wrote. A buffered writer flushes on drop-like scope end or on
  `flush[]`; there is no destructor, so flush explicitly.
- `readln` returns the byte count including the newline. It does not
  allocate; the caller's buffer bounds the line.
- A write error is an `IOError` value on the functions that return `T!E`.
  `io::print` reports a failed write and exits; it does not return an error.

## Example

```sigma run title="print and println"
use[std::io];

func main[] {
    io::print["out ", 42, "\n"];
    io::println[["line ", 7]];
}
```

```text expect=0
out 42
line 7
```

> **Lowering.** `io::out` is a compiler builtin lowered to a `write` syscall
> on the host target. `io::print` becomes one call per argument. A buffered
> writer holds a byte buffer and flushes it with the same syscall. There is
> no C stdio layer and no locale.

## Mixed values

`io::println` takes one `slice[any]`, so it can print values of different
types in order. `io::print` takes the same values without the brackets:

```sigma run
use[std::io];

func main[] {
    expr n: i64 = 42;
    expr x: f64 = 2.5;
    expr ok: bool = true;
    expr c: char = 'Z';
    expr s: str = "word";
    expr u: u8 = 7;
    io::println[["n=", n, " x=", x, " ok=", ok, " c=", c, " s=", s, " u=", u, " len=", s.len]];
}
```

```text expect=0
n=42 x=2.5 ok=true c=Z s=word u=7 len=4
```

- Each element is boxed as `any`: a type id and an address. A member such as
  `s.len` is read by value before it is boxed.
- `io::eprint[[...]]` takes the same slice and writes it to descriptor 2. It
  adds no newline, and the gate does not compare stderr.
- `io::print[a, b, ...]` writes each argument in order with no separator
  and no newline. It is lowered to one `io::out` per argument.
