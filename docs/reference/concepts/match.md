# `match`: selection by pattern

`match` evaluates a value, compares it with a list of patterns, and executes the
arm of the first pattern that matches. A pattern may also bind parts of the
value to names.

```text
match value {
    pattern => result,
    pattern => result,
    _ => result,
}
```

## `match` as an expression

A `match` whose arms are expressions has a value. All arms must have the same
type:

```sigma run title="match as an expression"
use[std::io];

func season[month: i64] return[str] {
    return match month {
        12 | 1 | 2 => "winter",
        3..5 => "spring",
        6..8 => "summer",
        9..11 => "autumn",
        _ => "no such month",
    };
}

func main[] {
    io::print[season[1], ", ", season[7], ", ", season[13], "\n"];
}
```

```text expect=0
winter, summer, no such month
```

`if` is a statement and has no value. A choice between two values is written as
a `match` on a `bool`: `match a > b { true => a, false => b }`.

## Exhaustiveness

The arms must cover every value of the operand's type. A `match` on an integer
or a `str` requires a `_` arm. A `match` on an enum requires an arm for each
variant or a `_` arm; the diagnostic lists the variants that are not covered:

```text
error[S041]: Non-exhaustive match: missing variants: C
```

A `match` that names every variant is rejected when a variant is added to the
enum, which identifies each place that requires a change. A `_` arm suppresses
that diagnostic.

## Patterns

| Pattern | Matches |
|---|---|
| `7`, `'x'`, `"text"`, `true` | an equal value |
| `1..9` | a value in the range, both ends included |
| `1 \| 3 \| 5` | any of the listed constants |
| `name` | any value, and binds it |
| `_` | any value |
| `(a, 0)` | a tuple whose elements match |
| `Circle`, `Circle[r]` | an enum variant; binds its payload |
| `Ok[v]`, `Err[e]` | the variants of a result |
| `i64[n]`, `str[s]`, `null` | the active member of a union |

Constant patterns may be strings, and tuple patterns may be nested:

```sigma run title="String and tuple patterns"
use[std::io];

func run[command: str, times: i64] return[str] {
    return match (command, times) {
        ("stop", _) => "stopping",
        ("go", 0) => "not moving",
        ("go", n) => match n > 9 { true => "running", false => "walking" },
        _ => "what?",
    };
}

func main[] {
    io::print[run["go", 0], ", ", run["go", 3], ", ", run["go", 12], ", ", run["stop", 1], "\n"];
}
```

```text expect=0
not moving, walking, running, stopping
```

## Order of evaluation

The operand is evaluated once. Patterns are tested in source order and the first
match is selected, so a specific pattern must precede a general one:

```sigma run title="Order of arms"
use[std::io];

func fizz[n: i64] return[str] {
    return match (n % 3, n % 5) {
        (0, 0) => "fizzbuzz",
        (0, _) => "fizz",
        (_, 0) => "buzz",
        _ => "-",
    };
}

func main[] {
    over[n = 9 to 15] { io::print[fizz[n], " "]; };
    io::print["\n"];
}
```

```text expect=0
fizz buzz - fizz - - fizzbuzz 
```

If the arm `(0, 0)` were last, the value 15 would select `(0, _)`.

## Payloads

An arm binds the payload of an enum variant to names. The payload is accessible
only within that arm:

```sigma run title="Binding a payload"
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
    io::print[area[Shape.Circle[2.0]], " ", area[Shape.Rect[3.0, 4.5]], " ", area[Shape.Empty], "\n"];
}
```

```text expect=0
12.56636 13.5 0.0
```

Each position of a payload pattern is a name or `_`. A constant in that position
is S006.

## `match` as a statement

An arm may be a block. A block arm has no value, and a `match` with block arms is
a statement:

```sigma run title="match as a statement"
use[std::io];

func main[] {
    mut good = 0;
    mut bad = 0;
    over[n = 1 to 7] {
        match n % 3 {
            0 => { set good += 1; },
            1 => { set bad += 1; },
            _ => { },
        };
    };
    io::print[good, " ", bad, "\n"];
}
```

```text expect=0
2 3
```

In a `match` that is used as an expression, an arm may instead leave the
function:

```sigma run title="An arm that returns"
use[std::io];
use[std::core::strings];

func double[text: str] return[i64] {
    expr n = match strings::parse_i64[text] {
        Ok[v] => v,
        Err[_] => { return -1; },
    };
    return n * 2;
}

func main[] {
    io::print[double["21"], " ", double["x"], "\n"];
}
```

```text expect=0
42 -1
```

## Restrictions

- An arm has no additional condition. `n if[n > 3] =>` is a syntax error.
- There is no pattern for the fields of a store.
- `|` does not combine enum variants. Each variant requires its own arm.
- Control does not fall through from one arm to the next.

> **Lowering.** A match over dense integers or an enum becomes a `switch`, a jump
> table. Other matches become a sequence of comparisons.

Reference: [Patterns](../statements/patterns.md),
[Enums](../types/enums.md), [Unions](../types/unions.md).
