# `?T` and `null`: optional values

`?T` is the union `T | null`. A value of this type is either a `T` or `null`. It
represents the regular absence of a value, such as a search without a match or a
setting that was not given.

## Construction

A value of type `T` converts to `?T` implicitly:

```sigma run title="An optional result"
use[std::io];

func find[xs: slice[i64], wanted: i64] return[?i64] {
    over[i = 0 until xs.len] {
        if[xs[i] == wanted] { return i as i64; };
    };
    return null;
}

func main[] {
    expr xs: array[i64, 4] = [5, 8, 13, 21];
    match find[xs[..], 13] {
        i64[at] => io::print["at ", at, "\n"],
        null => io::print["not there\n"],
    };
    io::print[find[xs[..], 4] catch[-1], "\n"];
}
```

```text expect=0
at 2
-1
```

A `?T` is not a `T`. Arithmetic on a `?i64` is S004.

The arms of a `match` expression must have one type, so
`match n { 1 => 2, _ => null }` is S006. The `null` is returned from an `if` or
from a block arm.

## Extraction

| Form | Semantics |
|---|---|
| `match x { i64[v] => a, null => b }` | selects by presence and binds the value |
| `x catch[v]` | the value, or `v` |
| `x?` | the value, or returns `null` from the enclosing function |
| `x as i64` | the value; traps R003 if `x` is `null` |

The arm for the value names its type: `i64[v]`, `str[s]`, `User[u]`.

`?` requires that the enclosing function returns an optional:

```sigma run title="Propagation of null"
use[std::io];

func manager_of[person: i64] return[?i64] {
    if[person == 1] { return 2; };
    if[person == 2] { return 3; };
    return null;
}

func grand_manager[person: i64] return[?i64] {
    expr first = manager_of[person]?;
    return manager_of[first]?;
}

func main[] {
    io::print[grand_manager[1] catch[0], " ", grand_manager[2] catch[0], "\n"];
}
```

```text expect=0
3 0
```

`as` asserts that a value is present and should be used only where that has been
established.

## Test for presence

`==` and `!=` are not defined between an optional and `null` (S004). The module
`std::core::option` provides the test:

```sigma run title="std::core::option"
use[std::io];
use[std::core::option];

func main[] {
    expr a: ?i64 = 5;
    expr b: ?i64 = null;
    io::print[option::is_some[a], " ", option::is_none[b], " ", option::unwrap_or[b, 7], "\n"];
}
```

```text expect=0
true true 7
```

Where the value is used afterwards, a `match` performs the test and the
extraction together.

## Early return

An arm that returns leaves the value in scope for the remainder of the function:

```sigma run title="Extraction with an early return"
use[std::io];

func greet[name: ?str] {
    expr n = match name {
        str[s] => s,
        null => {
            io::print["hello, whoever you are\n"];
            return;
        },
    };
    io::print["hello, ", n, "\n"];
}

func main[] {
    greet["ada"];
    greet[null];
}
```

```text expect=0
hello, ada
hello, whoever you are
```

## Optional fields

A field of optional type with the default `null` may be omitted at construction:

```sigma run title="An optional field"
use[std::io];

store User {
    name: str;
    age: ?i64 = null;
}

func show[u: User] {
    match u.age {
        i64[n] => io::print[u.name, ", ", n, "\n"],
        null => io::print[u.name, ", age unknown\n"],
    };
}

func main[] {
    show[User[name = "Ada", age = 36]];
    show[User[name = "Bob"]];
}
```

```text expect=0
Ada, 36
Bob, age unknown
```

## Pointers

The type `ptr[T]` does not include `null`. A pointer that may be null has the type
`ptr[T] | null` and must be matched before it is dereferenced.

A nullable pointer is represented by one word in which the address 0 denotes
`null`. Other optionals require a tag:

```sigma run title="Representation"
use[std::io];

type MaybeInt = ?i64;
type MaybePtr = ptr[i64] | null;

func main[] {
    io::print[sizeof(MaybeInt), " ", sizeof(MaybePtr), "\n"];
}
```

```text expect=0
16 8
```

## Relation to results

`?T` does not record a reason for the absence. Where the caller may need the
reason, the function should return [`T!E`](result.md).

> **Lowering.** `?T` is a tagged union. A nullable pointer is a plain address.

Reference: [Unions and optionals](../types/unions.md).
