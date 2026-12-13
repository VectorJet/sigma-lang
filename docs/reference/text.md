# Text

`str` is a length-delimited byte string: `{ data: ptr[u8], len: u64 }`. It is
not null-terminated and it is not a `char` array. `cstr` is the
null-terminated form for C.

## Syntax

```text
str-type  := "str" | "cstr"
char      := "'" any "'"            // one Unicode scalar value
fstring   := 'f"' { any | "{" expr "}" | "{{" | "}}" } '"'
```

## Rules

- A string literal is `str`. Its bytes are UTF-8. `len[s]` counts bytes, not
  characters.
- `s[i]` is one byte (`u8`). Slicing gives another `str`: `s[1..3]` includes
  both ends. A byte index is not a character index.
- `==`, `!=`, `<`, `>` and the other comparisons work on whole strings and
  compare bytes lexicographically. There is no implicit comparison with
  `cstr`.
- Concatenation of runtime strings allocates; use a library function such as
  `strings::concat`. Compile-time concatenation of two literals folds.
- An `f"..."` literal splices its items where it stands. `{expr}` inserts a
  value, `{{` and `}}` are literal braces, and the result is one `str`
  literal. Nested f-strings are allowed.
- `char` is one Unicode scalar (`u32`). A `char` literal uses single quotes:
  `'Z'`, `'λ'`. A byte literal `b'Z'` is a `u8`.
- `cstr` conversions are explicit: `"text"` to `cstr` is allowed for a
  literal; a runtime `str` needs a terminator and is not converted
  implicitly.

## Example

```sigma run title="Format strings"
use[std::io];

func main[] {
    expr name = "sigma";
    expr n = 42;
    io::print[f"hello {name}, n={n}, sum={n + 1}\n"];
}
```

```text expect=0
hello sigma, n=42, sum=43
```

Bytes, slices, and comparison:

```sigma run title="Indexing and slicing text"
use[std::io];

func main[] {
    expr s = "hello";
    expr c: char = 'Z';
    io::print[len[s], " ", s[1..3], " ", s == "hello", " ", c, "\n"];
}
```

```text expect=0
5 ell true Z
```

> **Lowering.** `str` is the sigIL aggregate `{ ptr(u8), i64 }`, passed by
> value. A literal is a `data` block with its length. `f"..."` is built at
> the call site from its parts; it does not format through a runtime
> library. `char` is a `u32`.

## Owned text

A `str` never allocates. Operations that produce new text live in
`std::collections::text`, take an allocator, and return an owned value or an
allocation error. Free the result with `text::free`.

```sigma run
use[std::io];
use[std::core::strings];
use[std::collections::text];
use[std::alloc::heap];

func run[] return[i64!heap::AllocError] {
    expr hw = text::concat["hello, ", "world"]?;
    io::print[hw, "|"];
    expr parts: array[str, 3] = ["a", "b", "c"];
    expr j = text::join[parts, "-"]?;
    io::print[j, "|", strings::len[j], "\n"];
    text::free[hw];
    text::free[j];
    return Ok[0];
}

func main[] {
    match run[] {
        Ok[v] => {},
        Err[e] => io::print["oom\n"],
    };
}
```

```text expect=0
hello, world|a-b-c|5
```

- `text::concat[a, b]` copies both inputs into one new block.
- `text::join[parts, sep]` sums the part lengths, then copies each part and
  the separator.
- `text::builder_new[alloc]` returns a builder with `append` and
  `to_owned`; both may fail with the allocator's error.
- The allocator is explicit and `text::free` is explicit. An owned `str`
  releases nothing at scope exit.

## Bytes in a `str`

Indexing a `str` yields a `u8`, not a `char`. A byte literal compares
without a conversion:

```sigma run
use[std::io];

func plus[text: str, i: i64] return[bool] {
    return text[i] == b'+';
}

func main[] {
    if[plus["a+b", 1]] {
        io::out["yes\n"];
    };
}
```

```text expect=0
yes
```

- `b'+'` is a `u8`; `'+'` is a `char` (`u32`). Comparing a `str` element to a
  `char` is S004, with a hint to use the byte literal.
- A multi-byte character occupies several indices; `text[i]` is one byte of
  its UTF-8 encoding.
- A `str` literal is static storage. Indexing it does not copy the string.

## Fields

A `str` value has two read-only fields:

| Field | Type | Meaning |
|---|---|---|
| `.data` | `ptr[u8]` | the first byte |
| `.len` | `i64` | the byte count |

- `s.data` is the address a C function expects; pass `s.len` with it. Sigma
  does not append a terminator.
- `s.len` is an `i64`, the same value as `len[s]`.
- The fields are read-only. A `mut slice[u8]` is the writable view of a
  buffer, not a `str`.
- A `cstr` is a different value: a pointer that ends at a zero byte. A
  string literal converts in a `cstr` slot, as in `expr cs: cstr = "end";`.
