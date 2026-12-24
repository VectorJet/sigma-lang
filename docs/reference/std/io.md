# Input and output

`std::io` provides output of values, line input, and the reader and writer types used by
other modules.

## Output

| Function | Semantics |
|---|---|
| `io::print[a, b, ...]` | writes each value to standard output, without separators or a newline |
| `io::println[[a, b, ...]]` | as `print`, followed by a newline; takes one slice |
| `io::eprint[[a, b, ...]]` | writes to standard error, without a newline; takes one slice |

```sigma run title="Output"
use[std::io];

func main[] {
    expr ok = true;
    io::print["n=", 42, " x=", 2.5, " ok=", ok, " c=", 'Z', "\n"];
    io::println[["the same", " with ", "println"]];
}
```

```text expect=0
n=42 x=2.5 ok=true c=Z
the same with println
```

- `io::print` accepts numbers, `bool`, `char`, and `str`. A `u8` is written as a number;
  `b as char` writes the character.
- `println` and `eprint` take a `slice[any]`, which is why their arguments are written in
  two bracket groups.
- Slices, stores, and enums are not printable. `@tagName[e]` is the name of an enum
  variant.
- [Formatting](fmt.md) describes width, precision, and base.

## Line input

`io::readln[buf]` reads one line of standard input into a buffer and returns its length
without the newline:

```sigma compile
use[std::io];
use[std::core::strings];

func main[] {
    mut buf: array[u8, 128];
    io::print["name? "];
    expr n = io::readln[buf[..]];
    io::print["hello ", strings::trim[buf[0 until n] as str], "\n"];
}
```

The result is 0 for an empty line and at the end of input. A `buf_reader` distinguishes
the two cases. A line that exceeds the buffer is returned in parts.

## Buffering

Each call of `io::print` performs a write. A `buf_writer` collects output in memory:

```sigma run title="Buffered output"
use[std::io];
use[std::io::buffered];

func main[] {
    mut out: buffered::buf_writer = buffered::buf_writer[fd = io::STDOUT_FILENO, len = 0];
    over[i = 1 to 3] { out.write["line\n"]; };
    out.flush[];
}
```

```text expect=0
line
line
line
```

Buffered data is written by `flush[]`. It is lost if the program ends without a flush.

A `buf_reader` buffers input. `read_line` returns the length of the line without its
newline, or -1 at the end of input:

```sigma run title="Reading a file line by line"
use[std::io];
use[std::io::buffered];
use[std::fs];
use[std::fs::file];

func main[] return[i64!_] {
    expr path = "/tmp/sigma-doc-lines.txt";
    file::save[path, "alpha\n\nbeta\n"]?;
    defer fs::remove[path] catch[0];

    mut f = file::open_file[path, fs::O_RDONLY]?;
    mut r: buffered::buf_reader = buffered::buf_reader[fd = f.raw_fd[], pos = 0, len = 0];
    mut line: array[u8, 80];
    mut count = 0;
    mut n = r.read_line[line[..]];
    limit[n >= 0] {
        set count += 1;
        io::print[count, ": ", line[0 until n] as str, "\n"];
        set n = r.read_line[line[..]];
    };
    f.close[];
    return Ok[0];
}
```

```text expect=0
1: alpha
2: 
3: beta
```

## Writers and readers

A `writer` is a value that denotes a destination. A function that produces output takes a
writer as a parameter:

| Writer | Destination |
|---|---|
| `writer::stdout[]`, `writer::stderr[]` | the standard streams |
| `writer::fd_writer[fd]` | a file descriptor |
| `writer::text_writer[addr[b]]` | a `text::builder` |
| `writer::null_writer[]` | discards the output |

```sigma run title="Writers"
use[std::io];
use[std::io::writer];
use[std::alloc::heap];
use[std::collections::text];

func greet[w: writer::writer, name: str] return[i64!_] {
    w.write_str["hello "]?;
    w.write_str[name]?;
    return Ok[0];
}

func main[] return[i64!_] {
    greet[writer::stdout[], "screen"]?;
    io::print["\n"];

    mut b = text::builder_new[heap::default_allocator[]];
    defer b.release[];
    greet[writer::text_writer[addr[b]], "memory"]?;
    io::print[b.as_str[].len, " bytes: ", b.as_str[], "\n"];
    return Ok[0];
}
```

```text expect=0
hello screen
12 bytes: hello memory
```

A `reader` denotes a source: `reader::stdin[]` or `reader::fd_reader[fd]`. It is accepted
by functions of the library that consume a stream. Application code normally reads from a
`File`, a network stream, or a `buf_reader`.

## Related modules

| Module | Contents |
|---|---|
| `std::io::format` | numbers, hexadecimal output, and padding on a writer |
| `std::io::terminal` | raw mode, window size, and control sequences; see also [Terminal](term.md) |
| `std::io::concurrency` | tasks and runtimes; see [Concurrency](concurrency.md) |

> **Lowering.** The compiler expands `io::print` into one typed operation per argument and
> collects the output of a call in a buffer. The C library is not used.
