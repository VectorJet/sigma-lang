# `over`: range iteration

`over` executes a block once for each integer in a range. The index is declared
by the loop and is immutable.

```sigma run title="Exclusive and inclusive ranges"
use[std::io];

func main[] {
    over[i = 0 until 4] { io::print[i, " "]; };
    io::print["| "];
    over[i = 1 to 4] { io::print[i, " "]; };
    io::print["\n"];
}
```

```text expect=0
0 1 2 3 | 1 2 3 4 
```

- `a until b` excludes `b`. The range `0 until n` covers the valid indexes of a
  sequence of `n` elements.
- `a to b` includes `b`.

A range whose start is past its end is empty. An empty range is not an error.

## Properties

`over` differs from the equivalent three-group [`limit`](limit.md) in three
respects:

1. The index cannot be assigned (S009).
2. Both bounds are evaluated once, before the first iteration.
3. An inclusive range may end at the maximum value of its type.

```sigma run title="A range that ends at the type's maximum"
use[std::io];

func main[] {
    expr first: u8 = 253;
    expr last: u8 = 255;
    over[b = first to last] { io::print[b, " "]; };
    io::print["\n"];
}
```

```text expect=0
253 254 255 
```

The corresponding `limit` would increment a `u8` that holds 255 and trap on
overflow.

## Sequences

`over` iterates over integers. The elements of a sequence are accessed by
index:

```sigma run title="Iterating over an array"
use[std::io];

func main[] {
    expr names: array[str, 3] = ["ada", "grace", "edsger"];
    over[i = 0 until names.len] {
        expr name = names[i];
        io::print[i + 1, ". ", name, " (", name.len, ")\n"];
    };
}
```

```text expect=0
1. ada (3)
2. grace (5)
3. edsger (6)
```

When the range is `0 until xs.len`, the index is within bounds in every
iteration, and the compiler may omit the bounds check.

## `step` and `reverse`

`step n` advances by `n`. `reverse` counts down, and the bounds are then written
from high to low.

```sigma run title="step and reverse"
use[std::io];

func main[] {
    over[i = 0 to 10 step 5] { io::print[i, " "]; };
    io::print["| "];
    over[i = 3 to 1 reverse] { io::print[i, " "]; };
    io::print["| "];
    over[i = 9 to 0 step 3 reverse] { io::print[i, " "]; };
    io::print["\n"];
}
```

```text expect=0
0 5 10 | 3 2 1 | 9 6 3 0 
```

- `step` precedes `reverse`.
- The step must be a positive compile-time integer. A step computed at run time
  requires `limit`.
- A descending range requires `reverse`. A negative step is not a substitute.

`over[i = 0 until 3 reverse]` is empty, since 3 is not below 0. A sequence is
visited in reverse from its last index:

```sigma run title="Iterating in reverse"
use[std::io];

func main[] {
    expr xs: array[i64, 3] = [10, 20, 30];
    over[i = 2 to 0 reverse] { io::print[xs[i], " "]; };
    io::print["\n"];
}
```

```text expect=0
30 20 10 
```

## Evaluation of the bounds

A change to a variable that was used in a bound does not affect the loop:

```sigma run title="The bounds are evaluated once"
use[std::io];

func main[] {
    mut n = 3;
    over[i = 0 until n] {
        set n = 1;
        io::print[i, " "];
    };
    io::print["\n"];
}
```

```text expect=0
0 1 2 
```

Consequently, elements appended to a list during the loop are not visited. A
loop that must observe such changes is written
`limit[i = 0][i < list.count[]][i += 1]`.

## Early exit

`break`, `continue`, and `return` have the semantics described for
[`limit`](limit.md#break-and-continue). `continue` advances the index.

```sigma run title="break and continue"
use[std::io];

func is_prime[n: i64] return[bool] {
    if[n < 2] { return false; };
    over[d = 2 until n] {
        if[d * d > n] { break; };
        if[n % d == 0] { return false; };
    };
    return true;
}

func main[] {
    over[n = 1 to 30] {
        guard[is_prime[n]] else { continue; };
        io::print[n, " "];
    };
    io::print["\n"];
}
```

```text expect=0
2 3 5 7 11 13 17 19 23 29 
```

## Nested ranges

The bounds of an inner range may refer to the outer index:

```sigma run title="Nested ranges"
use[std::io];

func main[] {
    over[row = 1 to 4] {
        over[col = 1 to row] { io::print[row * col, " "]; };
        io::print["\n"];
    };
}
```

```text expect=0
1 
2 4 
3 6 9 
4 8 12 16 
```

## Diagnostics

| Source | Result |
|---|---|
| `over[i = 0 to xs.len]` with an access to `xs[i]` | R001 in the last iteration; use `until` |
| `over[x in xs]` | syntax error |
| `set i += 1;` in the body | S009 |
| `over[i = 5 to 1]` | empty range; `reverse` is required |
| `reverse step 2` | syntax error; `step` precedes `reverse` |

> **Lowering.** The index is a register. The bound is held in a second register
> and compared once per iteration. There is no range object.

Reference: [Control flow](../statements/control-flow.md).
