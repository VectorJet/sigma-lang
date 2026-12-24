# Enums and optionals

A value of a store holds all of its fields. A value of a `store[enum]` holds one of
several variants. An optional holds a value or `null`.

## Enums

```sigma run title="An enum and an exhaustive match"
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
    io::print["\n"];
}
```

```text expect=0
Red Green Yellow Red 
```

`@tagName` is the name of a variant as text. A `match` that names every variant is
rejected when a variant is added to the enum; a `_` arm suppresses this diagnostic.

## Payloads

A variant may carry values. A `match` arm binds them:

```sigma run title="Variants with a payload"
use[std::io];

store[enum] Shape {
    Circle[f64];
    Rect[f64, f64];
    Empty;
}

func area[s: Shape] return[f64] {
    return match s {
        Circle[r] => 3.14159 * r * r,
        Rect[w, h] => w * h,
        Empty => 0.0,
    };
}

func main[] {
    expr shapes: array[Shape, 3] = [Shape.Circle[1.0], Shape.Rect[2.0, 3.5], Shape.Empty];
    over[i = 0 until shapes.len] { io::print[area[shapes[i]], "\n"]; };
}
```

```text expect=0
3.14159
7.0
0.0
```

A payload is accessible only in the arm of its variant.

## Optionals

`?T` is the type of values that are either a `T` or `null`:

```sigma run title="An optional result"
use[std::io];

func index_of[xs: slice[i64], wanted: i64] return[?i64] {
    over[i = 0 until xs.len] {
        if[xs[i] == wanted] { return i as i64; };
    };
    return null;
}

func main[] {
    expr xs: array[i64, 3] = [10, 20, 30];
    match index_of[xs[..], 20] {
        null => io::print["not found\n"],
        i64[at] => io::print["found at ", at, "\n"],
    };
    expr at = index_of[xs[..], 99] catch[-1];
    io::print[at, "\n"];
}
```

```text expect=0
found at 1
-1
```

The conversion with `as` is required because `xs.len`, and therefore `i`, is of type
`u64`.

An optional must be resolved before its value is used. `catch[v]` yields `v` if the
optional is `null`.

## Exercises

1. Declare an enum `Op { Add; Sub; Mul; }` and write
   `apply[o: Op, a: i64, b: i64] return[i64]`.
2. Write `first_word[s: str] return[?str]`, which returns `null` for a text that
   consists of spaces.

In depth: [`store[enum]`](../concepts/enum.md),
[`?T` and `null`](../concepts/optional.md).
Reference: [Enums](../types/enums.md),
[Unions and optionals](../types/unions.md).
Next: [Error handling](errors.md)
