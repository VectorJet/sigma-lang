# Text

`std::core::strings` examines text and does not allocate. `std::collections::text`
constructs text.

## Examination

```sigma run title="Searching, trimming, and comparison"
use[std::io];
use[std::core::strings];

func main[] {
    expr s = "  name = sigma  ";
    expr t = strings::trim[s];
    expr at = strings::find[t, "="];
    io::print[strings::trim[t[0 until at]], "|", strings::trim[t[at + 1..]], "\n"];
    io::print[strings::starts_with[t, "name"], " ", strings::contains[t, "SIG"], " "];
    io::print[strings::equal_fold["Sigma", "SIGMA"], "\n"];
}
```

```text expect=0
name|sigma
true false true
```

| Function | Result | Semantics |
|---|---|---|
| `strings::len[s]` | `i64` | the length in bytes; `s.len` is the same value as a `u64` |
| `strings::is_empty[s]` | `bool` | whether the length is 0 |
| `strings::equal[a, b]` | `bool` | equality, as `a == b` |
| `strings::equal_fold[a, b]` | `bool` | equality without regard to ASCII case |
| `strings::compare[a, b]` | `i64` | negative, 0, or positive, in byte order |
| `strings::find[s, part]` | `i64` | the first position, or -1 |
| `strings::find_byte[s, b]`, `rfind_byte` | `i64` | the first or last position, or -1 |
| `strings::contains[s, part]` | `bool` | whether `part` occurs |
| `strings::starts_with[s, p]`, `ends_with` | `bool` | prefix and suffix tests |
| `strings::count_byte[s, b]` | `i64` | the number of occurrences |
| `strings::trim[s]`, `trim_start`, `trim_end` | `str` | a view without surrounding whitespace |
| `strings::hash[s]` | `u64` | a hash value |

The functions `is_space`, `is_digit`, `is_alpha`, `is_alnum`, `is_upper`, `is_lower`,
`to_upper`, and `to_lower` operate on single bytes and recognize ASCII only.

Positions are byte offsets. [Text](../types/text.md) describes UTF-8 and characters.

## Conversion to integers

`parse_i64` converts a decimal integer with an optional sign. It fails with
`strings::ParseError`, whose members are `Empty`, `InvalidDigit`, and `Overflow`:

```sigma run title="Conversion to an integer"
use[std::io];
use[std::core::strings];

func show[s: str] {
    match strings::parse_i64[s] {
        Ok[n] => io::print[n, "\n"],
        Err[e] => io::print["\"", s, "\": ", @tagName[e], "\n"],
    };
}

func main[] {
    show["-42"];
    show["42 "];
    show[""];
}
```

```text expect=0
-42
"42 ": InvalidDigit
"": Empty
```

Surrounding whitespace is an `InvalidDigit` error.

## Splitting

The library has no function that splits a text into a list. The parts are obtained as
views, without allocation:

```sigma run title="Splitting at a separator"
use[std::io];
use[std::core::strings];

func main[] {
    mut rest = "red,green,blue";
    mut more = true;
    limit[more] {
        expr at = strings::find_byte[rest, b','];
        if[at < 0] {
            io::print["[", rest, "]\n"];
            set more = false;
        } else {
            io::print["[", rest[0 until at], "]"];
            set rest = rest[at + 1..];
        };
    };
}
```

```text expect=0
[red][green][blue]
```

## Construction

| Function | Semantics |
|---|---|
| `text::concat[a, b]` | concatenates two texts |
| `text::join[parts, sep]` | concatenates the parts, separated by `sep` |
| `text::builder_new[allocator]` | creates a builder |
| `text::free[s]` | releases an `own str` |

```sigma run title="join and builder"
use[std::io];
use[std::alloc::heap];
use[std::collections::text];

func main[] return[i64!_] {
    expr path = text::join[["usr", "local", "bin"], "/"]?;
    io::print[path[..], "\n"];
    text::free[path];

    mut b = text::builder_new[heap::default_allocator[]];
    defer b.release[];
    over[i = 0 until 3] {
        if[i > 0] { b.append["-"]?; };
        b.append["ab"]?;
    };
    io::print[b.as_str[], "\n"];
    return Ok[0];
}
```

```text expect=0
usr/local/bin
ab-ab-ab
```

`as_str[]` is a view that is valid until the next `append`. `to_owned[]` returns an
independent `own str`. `clear[]` empties the builder and retains its memory. Numbers are
appended through [`std::fmt`](fmt.md) or an f-string.
