# Meta-types

Types have types. A concrete type belongs to a meta-type family (`num`,
`word`, `logical`, `array`, `container`, `aggregate`, `callable`, `ptr`,
`union`). `typeof` asks for the family; the answer is a compile-time value.

## Syntax

```text
typeof    := "typeof" type | "typeof" "typeof" type
match     := "match" "typeof" "[" T "]" "{" family "=>" expr { "," ... } "}"
reflect   := "@typeInfo" "[" T "]" "." ( "family" | "kind" | "size" | "align" | "name" )
bound     := "[" T ":" family { "+" family } "]"
```

## Rules

- `typeof i64` is `num`. `typeof str` is `word`. `typeof typeof i64` is
  `meta`: the family of a family.
- A meta-type parameter is an implicit generic. `func f[x: num]` means one
  instance per concrete argument type. `return[num]` is deduced from the
  first return.
- A meta-type is never instantiated. It cannot be a store field, an array
  element, a pointee, an `as` target, or an untyped binding (S086).
- `typeof` folds during checking and leaves no runtime value.
- `match typeof[T]` chooses one arm while checking and discards the rest.
- `@typeInfo[T].family` is the same classification as a value usable in an
  expression. `.kind` distinguishes a structype from an optype, and a store
  from other aggregates.
- Bounds compose with `+`: `T: container + array` admits arrays and
  mathematical types that are also arrays.

## Example

```sigma run title="Matching on a type"
use[std::io];

func kind_of[T][v: T] return[str] {
    return match typeof[T] {
        num => "numeric",
        word => "text",
        _ => "other",
    };
}

func main[] {
    io::print[kind_of[5], " ", kind_of["s"], " ", @typeInfo[i64].family, " ", typeof typeof i64 == meta, "\n"];
}
```

```text expect=0
numeric text num true
```

> **Lowering.** Nothing. `typeof`, `@typeInfo`, and a meta-bound instantiation
> are resolved before sigIL. A generic function is emitted once per concrete
> type argument set, with no tag and no vtable.
