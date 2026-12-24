# Unions and optionals

A union holds one value of one of several types, with a tag that says which.
`T | null` is the optional pattern, and `?T` is its short spelling.
`Result[T, E]` is an enum store; see [Errors](../correctness/errors.md).

Detailed description: [`?T` and `null`](../concepts/optional.md).

## Syntax

```text
union-type := type "|" type { "|" type }
optional   := "?" type | type "|" "null"
construct  := assignment of a value of a member type
match      := "match" expr "{" type [ "[" name "]" ] "=>" expr { "," ... } "}"
tag        := expr "." "tag"
extract    := expr "as" type
```

## Rules

- Assigning a value whose type is a member sets the tag and stores the
  payload. There is no constructor name for an anonymous union.
- `match` on a union names member types. `str[s]` binds the payload; `i64`
  matches without a binding. `_` is a wildcard. The match must be exhaustive
  (S041).
- For an anonymous union, `.tag` is the variant index, counted from 0 in
  declaration order. For a `store[enum]`, `.tag` is the variant's
  discriminant value; see [Enums](enums.md).
- `u as T` extracts a payload and traps R003 if the tag is not `T`.
- A nullable pointer costs one word: address 0 is `null`, so no tag is added.
- `?T` is exactly `T | null`. `std::core::option` provides `is_some`,
  `unwrap_or`, and the rest over that type.
- A union is not a pointer and not a generic container. A union of stores
  carries the largest payload inline.

## Example

```sigma run title="Matching on a union"
use[std::io];

func show[u: i64 | str] {
    match u {
        i64 => io::print["int ", u],
        str[s] => io::print["str ", s],
    };
    io::out["\n"];
}

func main[] {
    mut u: union[i64, str] = 42;
    show[u];
    set u = "hi";
    show[u];
    io::print["tag ", u.tag, "\n"];
}
```

```text expect=0
int 42
str hi
tag 1
```

Optionals use the same match:

```sigma run title="Optionals"
use[std::io];

func show[x: i64 | null] {
    match x {
        null => io::out["none\n"],
        i64[v] => io::print["some ", v, "\n"],
    };
}

func main[] {
    show[null];
    show[7];
}
```

```text expect=0
none
some 7
```

> **Lowering.** A union is a tagged struct `{ tag, payload }`, sized to the
> largest member plus the tag. A nullable pointer uses address 0 as the tag,
> so it stays one word. `as` emits `chk union` before the payload load.
