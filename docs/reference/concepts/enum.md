# `store[enum]`: enumerations and tagged unions

`store[enum]` declares a type whose values are drawn from a fixed list of
variants. A value holds exactly one variant. A variant may carry a payload.

## Enumerations without payloads

```sigma run title="An enumeration"
use[std::io];

store[enum] Light { Red; Yellow; Green; }

func next[l: Light] return[Light] {
    return match l {
        Red => Light.Green,
        Green => Light.Yellow,
        Yellow => Light.Red,
    };
}

func main[] {
    mut l = Light.Red;
    over[i = 0 until 4] {
        io::print[@tagName[l], " "];
        set l = next[l];
    };
    io::print[l == Light.Green, "\n"];
}
```

```text expect=0
Red Green Yellow Red true
```

- A variant is written `Light.Red`. Within a `match` on a `Light` it is written
  `Red`.
- `==` and `!=` are defined if no variant has a payload. Ordering comparisons are
  not defined (S004).
- `@tagName[l]` is the name of the variant as a `str`.

An enumeration is distinct from every integer type. A value outside the declared
variants cannot be constructed in safe code.

## Variants with payloads

A variant may declare payload types. Each variant has its own payload:

```sigma run title="Variants with payloads"
use[std::io];

store[enum] Payment {
    Cash;
    Card[str, i64];
    Transfer[str];
}

func describe[p: Payment] {
    match p {
        Cash => io::print["cash\n"],
        Card[name, last4] => io::print["card of ", name, " ending in ", last4, "\n"],
        Transfer[iban] => io::print["transfer from ", iban, "\n"],
    };
}

func main[] {
    describe[Payment.Cash];
    describe[Payment.Card["Ada", 4242]];
    describe[Payment.Transfer["DE12"]];
}
```

```text expect=0
cash
card of Ada ending in 4242
transfer from DE12
```

A payload is accessible only through a `match` arm that names its variant.

## Representation of states

An enumeration with payloads can exclude states that a store would permit:

```text
store Connection {              store[enum] Connection {
    connected: bool;                Closed;
    address: str;                   Opening[str];
    error: str;                     Open[str, i64];
    socket: i64;                    Failed[str];
}                               }
```

The store admits values in which `connected` is true and `error` is set, and
every function that receives such a value must account for them. The enumeration
has no representation for them. An enumeration is appropriate when the validity
of some fields depends on the value of another.

The following scanner represents its state as an enumeration:

```sigma run title="A state machine"
use[std::io];

store[enum] State { Outside; Inside; }

func count_words[s: str] return[i64] {
    mut state = State.Outside;
    mut words = 0;
    over[i = 0 until s.len] {
        expr space = s[i] == b' ';
        match state {
            Outside => {
                if[!space] {
                    set words += 1;
                    set state = State.Inside;
                };
            },
            Inside => {
                if[space] { set state = State.Outside; };
            },
        };
    };
    return words;
}

func main[] {
    io::print[count_words["  the  quick brown fox "], "\n"];
}
```

```text expect=0
4
```

## Tags

Each variant has an integer tag. The first variant has tag 0 unless a value is
given, and each further variant has the tag of its predecessor plus one:

```sigma run title="Explicit tags"
use[std::io];

store[enum] Status {
    Ok = 200;
    Created;
    NotFound = 404;
}

func main[] {
    io::print[Status.Created.tag, " ", Status.NotFound.tag, " ", sizeof(Status), "\n"];
}
```

```text expect=0
201 404 2
```

The backing type is the smallest integer type that represents every tag.
`store[enum, u8]` selects it explicitly.

An integer does not convert to an enumeration with `as` (S006). The conversion
is written as a function that handles values without a variant:

```sigma run title="Conversion from an integer"
use[std::io];

store[enum] Level { Low; High; }

func level_of[n: i64] return[?Level] {
    if[n == 0] { return Level.Low; };
    if[n == 1] { return Level.High; };
    return null;
}

func main[] {
    match level_of[1] {
        Level[l] => io::print[@tagName[l], "\n"],
        null => io::print["no such level\n"],
    };
}
```

```text expect=0
High
```

## Recursive enumerations

A payload may be a pointer to the enumeration itself. This form represents
trees:

```sigma run title="An expression tree"
use[std::io];

store[enum] Ex {
    Num[i64];
    Add[ptr[Ex], ptr[Ex]];
    Mul[ptr[Ex], ptr[Ex]];
}

func eval[e: noescape ptr[Ex]] return[i64] {
    return match deref[e] {
        Num[n] => n,
        Add[a, b] => eval[a] + eval[b],
        Mul[a, b] => eval[a] * eval[b],
    };
}

func main[] {
    mut two = Ex.Num[2];
    mut three = Ex.Num[3];
    mut sum = Ex.Add[addr[two], addr[three]];
    mut all = Ex.Mul[addr[sum], addr[three]];
    io::print[eval[addr[all]], "\n"];
}
```

```text expect=0
15
```

## Related types

`T!E` is an enumeration with the variants `Ok` and `Err`; see
[Results](result.md). An `errset` is an enumeration of errors. `?T` is the union
`T | null`; see [Optionals](optional.md).

## Restrictions

- An enumeration has no operations (C028). Functions take it as a parameter.
- Payload fields have no names. A payload with many fields should be a store.
- The size of the type is determined by its largest variant.

> **Lowering.** An enumeration without payloads is an integer of the backing
> type. With payloads it is a tag followed by storage for the largest payload. A
> `match` is a `switch` on the tag.

Reference: [Enums](../types/enums.md).
