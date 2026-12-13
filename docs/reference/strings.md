# Strings (`std::core::strings`)

`str` is a byte string; the `strings` module reads and searches one without
allocating. A result that needs new storage belongs to
`std::collections::text` and an allocator.

## Functions

| Function | Returns | Meaning |
|---|---|---|
| `strings::len[s]` | `u64` | byte length |
| `strings::equal[a, b]` | `bool` | byte equality |
| `strings::compare[a, b]` | `i64` | lexicographic order |
| `strings::contains[s, needle]` | `bool` | substring test |
| `strings::starts_with[s, prefix]` | `bool` | prefix test |
| `strings::ends_with[s, suffix]` | `bool` | suffix test |
| `strings::find[s, needle]` | `i64` | byte index, or `-1` |
| `strings::find_byte[s, b]` | `i64` | byte index, or `-1` |
| `strings::count_byte[s, b]` | `i64` | occurrences of one byte |
| `strings::is_space[b]` | `bool` | space, tab, newline, return |
| `strings::is_digit[b]` | `bool` | ASCII `0`-`9` |
| `strings::trim[s]` | `str` | remove leading and trailing spaces |
| `strings::parse_i64[s]` | `?i64` | decimal parse, `null` on failure |

## Rules

- Indices are byte offsets, not character offsets. A multi-byte UTF-8
  character spans several indices.
- `find` returns the first index, or `-1`. It does not return an optional.
- `trim` returns a slice of the same storage. It allocates nothing.
- `equal` compares bytes and length. It does not normalize.
- `parse_i64` returns `?i64`. A leading `+` or `-` is accepted; an empty
  string, a space, or a digit that overflows is `null`.
- A slice of a `str` is a `str`: `s[a to b]` names bytes `a` through `b`.
  `s[a until b]` excludes `b`. Both are checked (R001).
- These functions take `str`. Use `as str` on a `slice[u8]` only when the
  bytes are valid text; the compiler does not validate UTF-8.

## Example

```sigma run title="String functions"
use[std::io];
use[std::core::strings];

func main[] {
    io::print[
        strings::len["sigma"],
        " ",
        strings::equal["a", "a"],
        " ",
        strings::contains["hello", "ell"],
        " ",
        strings::find["hello", "ll"],
        " [",
        strings::trim["  x  "],
        "]\n",
    ];
}
```

```text expect=0
5 true true 2 [x]
```

> **Lowering.** Each function is a loop over bytes. `len` is a field read.
> `equal` compares length first, then bytes. `find` is a two-pointer scan.
> `trim` adjusts the slice's address and length. None allocates.
