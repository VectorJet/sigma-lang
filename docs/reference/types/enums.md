# Enums

`store[enum]` declares a type whose values are a fixed set of variants. A
variant may carry a payload. The tag is an integer discriminant, which
need not match the variant's position in the declaration.

Detailed description: [`store[enum]`](../concepts/enum.md).

## Syntax

```text
enum-store := "store" "[" "enum" [ "," type ] "]" name "{" { variant } "}"
variant    := name [ "[" type { "," type } "]" ] [ "=" const-expr ] ";"
value      := name "." variant [ "[" args "]" ]
match-arm  := variant [ "[" names "]" ]
tag        := value "." "tag"
```

## Discriminants

- `A = 40; B;` gives `B` the discriminant 41. A variant with no explicit value
  takes the previous discriminant plus one; the first takes 0.
- The right side is a compile-time integer expression. A `const` is allowed:
  `Pending = BASE; Running;`.
- A repeated discriminant is an error, except with `#[c_enum]`.
- Discriminants may be negative. An enum with a negative discriminant needs a
  signed backing type.
- `.tag` is the discriminant value. It is not the ordinal: the second variant
  of `Pending = 40` has tag 41, and `Negative = 0 - 1` has tag -1.

## Backing width

- Without a backing type, the enum uses the smallest integer that holds every
  discriminant. `Status` with values 40 through 51 is one byte.
- `store[enum, i8]` fixes the backing type. This is how a C enum keeps its
  width, and how a negative variant gets a signed type.
- A discriminant that does not fit the backing type is an error.
- `sizeof(E)` is the backing size when the enum has no payload.

## Payload variants

- `Data[i64]` adds a payload to one variant. The store becomes a tagged
  union: `{ tag, payload }`, sized to the largest variant.
- Construct with `Tagged.Data[2]`. A tag-only variant is a value:
  `Tagged.Idle`.
- A `match` on the enum names the variants without the type prefix and binds
  the payload: `Data[x] => x`.
- Every variant must be covered, or a `_` arm must be present.

## Comparison

- `==` and `!=` compare two values of an enum whose variants carry no
  payload. The discriminants decide the result.
- An enum with a payload has no `==` (S004). Use `match`.
- An `errset` value compares the same way when its variants carry no payload.
- An enum value widens to an enum with a larger backing type when every
  discriminant is representable. A function may return `LargeMode` from a
  `SmallMode` argument.

## Example

```sigma run title="Explicit discriminants"
use[std::io];

store[enum] Status {
    Pending = 40;
    Running;
    Complete = 50;
    Failed;
}

store[enum, i8] SignedByte {
    Minimum = -128;
    Maximum = 127;
}

func code[s: Status] return[i64] {
    return match s {
        Pending => 40,
        Running => 41,
        Complete => 50,
        Failed => 51,
    };
}

func main[] {
    io::print[
        Status.Pending.tag,
        " ",
        Status.Running.tag,
        " ",
        Status.Complete.tag,
        " ",
        Status.Failed.tag,
        "\n",
        sizeof(Status),
        " ",
        sizeof(SignedByte),
        " ",
        code[Status.Failed],
        " ",
        Status.Running == Status.Running,
        " ",
        Status.Running == Status.Pending,
        "\n",
    ];
}
```

```text expect=0
40 41 50 51
1 1 51 true false
```

A payload variant adds the largest payload and its alignment:

```sigma run title="Enums with payloads"
use[std::io];

store[enum] Tagged {
    Idle = 3;
    Data[i64] = 19;
}

func payload[t: Tagged] return[i64] {
    return match t {
        Idle => 0,
        Data[x] => x,
    };
}

func main[] {
    io::print[sizeof(Tagged), " ", payload[Tagged.Data[2]], "\n"];
}
```

```text expect=0
16 2
```

> **Lowering.** An enum without a payload is an integer of the backing width.
> A match on it becomes a `switch` on the discriminant. An enum with a payload
> is `{ tag, payload }`; a match tests the tag and loads the payload field.
> `.tag` reads the tag; no table or name lookup is emitted.
