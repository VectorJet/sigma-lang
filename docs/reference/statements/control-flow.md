# Control flow

`if`, `limit`, `over`, and `guard` are statements. `match` is a statement or
gives a value. `return` leaves the function.

Detailed description: [`limit`](../concepts/limit.md),
[`over`](../concepts/over.md),
[`guard`](../concepts/guard.md),
[`match`](../concepts/match.md).

## Syntax

```text
if        := "if" "[" bool "]" block { "elif" "[" bool "]" block } [ "else" block ] ";"
limit     := "limit" [ [ "[" init "]" ] "[" bool "]" [ "[" step "]" ] ] block
over      := "over" "[" name "=" expr ( "to" | "until" ) expr [ "step" n ] [ "reverse" ] "]" block
guard     := "guard" "[" bool "]" "else" block ";"
match     := "match" expr "{" pattern "=>" expr { "," pattern "=>" expr } [ "," ] "}" ";"
```

## `if`

- The condition must be `bool`. An integer condition is S004.
- `if` gives no value. To choose between two values use `match`, or assign
  in each branch.

## `limit`

| Form | Meaning |
|---|---|
| `limit { }` | forever; leave with `break` or `return` |
| `limit[c] { }` | while `c` is true |
| `limit[c][step] { }` | while `c`, with `step` after each pass |
| `limit[i = 0][c][step] { }` | `init` once, then as above |

An assignment in the init or step slot needs no `set`. The three-group form
needs an init: an empty one is a parse error that names the shorter form.

## `over`

| Form | Visits |
|---|---|
| `over[i = a until b]` | `a` up to `b - 1` |
| `over[i = a to b]` | `a` up to `b` |
| `over[i = a to b step n]` | every `n`-th value from `a`; `n` is a positive constant |
| `over[i = a to b reverse]` | `a` down to `b` |

`i` cannot be assigned in the body. `over` counts; it does not iterate over a
collection directly.

```sigma run title="Ranges"
use[std::io];

func main[] {
    over[i = 0 to 4 step 2] { io::print[i, " "]; };
    over[i = 10 to 8 reverse] { io::print[i, " "]; };
    io::print["\n"];
}
```

```text expect=0
0 2 4 10 9 8 
```

## Leaving a loop

- `break;` leaves the innermost `limit` or `over`. `continue;` runs the
  loop's step and tests the condition again. Outside a loop both are S010.
- There are no loop labels. Use a flag or a function to leave several loops.
- `return` leaves the function. All three run the defers of the scopes they
  leave.
- `halt;` ends the process with status 1 and runs no defers.

```sigma run title="Skipping an iteration"
use[std::io];

func main[] {
    mut total: i64 = 0;
    over[i = 0 until 5] {
        if[i == 3] { continue; };
        set total += i;
    };
    io::print[total, "\n"];
}
```

```text expect=0
7
```

## `guard`

`guard[c] else { ... };` continues when `c` is true. Otherwise it runs the
block, which must end in `return`, `break`, `continue`, or `halt` (S088).

```sigma run title="Guard clauses"
use[std::io];

func positive[x: i64] return[i64] {
    guard[x > 0] else { return 0; };
    return x;
}

func main[] {
    io::print[positive[5], " ", positive[-2], "\n"];
}
```

```text expect=0
5 0
```

## `match`

- Arms are tried in order, and the first that matches runs.
- The arms must cover every value (S041); `_` covers the rest.
- As a value, each arm is an expression of the same type. An arm with a block
  `{ ... }` has no value (S006), but may `return`.

```sigma run title="match as a value"
use[std::io];

func main[] {
    expr n: i64 = 3;
    expr kind = match n {
        0 => "none",
        1..9 => "few",
        _ => "many",
    };
    io::print[kind, "\n"];
}
```

```text expect=0
few
```

[Patterns](patterns.md) lists what an arm can match.

> **Lowering.** `if` and `limit` become sigIL blocks and `jnz`. A dense
> integer `match` becomes `switch`, a jump table; other matches become a
> chain of compares.
