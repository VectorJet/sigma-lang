# Control flow

`if`, `limit`, `over`, `guard`, and `match` are statements. `break` and
`continue` act on the innermost loop. `return` leaves the function.

## Syntax

```text
if        := "if" "[" bool "]" block { "elif" "[" bool "]" block } [ "else" block ] ";"
limit     := "limit" [ "[" init "]" ] "[" bool "]" [ "[" step "]" ] block
over      := "over" "[" name "=" expr ( "to" | "until" ) expr "]" block
guard     := "guard" "[" bool "]" "else" block ";"
match     := "match" expr "{" pattern "=>" expr { "," pattern "=>" expr } "," "}" ";"
```

## Rules

- An `if` condition must be `bool`. An integer condition is S004.
- `limit[init][cond][step]` runs init once, tests cond before each pass, and
  runs step after each pass. One or two bracket groups are the condition and
  the step; the three-group form needs an init.
- `over[i = a until b]` visits `a .. b-1`. `over[i = a to b]` includes `b`.
- `guard[c] else { ... }` continues when `c` is true. The `else` block must
  leave the function or loop on every path (S088).
- `match` must be exhaustive (S041). `_` is the wildcard. `|` lists
  alternatives in one arm.
- `break;` exits the loop. `continue;` starts the next pass. Both are S010
  outside a loop.

## Example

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

`guard` checks the normal path and leaves the failure path explicit:

```sigma run title="Guard clauses"
use[std::io];

func positive[x: i64] return[i64] {
    guard[x > 0] else {
        return 0;
    };
    return x;
}

func main[] {
    io::print[positive[5], " ", positive[0 - 2], "\n"];
}
```

```text expect=0
5 0
```

> **Lowering.** `if` and `limit` become sigIL blocks and `jnz`. A dense
> integer `match` becomes `switch`, a jump table; other matches become a
> chain of compares. Bounds checks in `over` and indexing are `chk bounds`
> (R001), removed when the compiler proves them unnecessary.

## Loop forms

| Form | Meaning |
|---|---|
| `limit { }` | forever; leave with `break` or `return` |
| `limit[c] { }` | while `c` is true |
| `limit[c][step] { }` | while `c`, then `step` after each pass |
| `limit[i = 0][c][step] { }` | init once, test, body, step |
| `over[i = a to b step n] { }` | a range with an explicit step |
| `over[i = a until b] { }` | `a .. b-1` |
| `over[i = a to b] { }` | `a .. b`, inclusive |
| `over[i = a to b reverse] { }` | `a` down to `b` |

- The three-group `limit` needs an init. An empty init is a parse error
  that names the shorter form.
- `break;` exits the innermost loop. `continue;` runs the loop's step and
  tests the condition again. Defers registered in the pass run first.
- `halt;` ends the process with status 1. It does not unwind and does not
  run defers.
- `if` and `match` are statements. A block arm `{ ... }` is a statement, not
  a value, so an arm used as a value must be an expression or a `return`.
- A chained comparison `a < b < c` evaluates `b` once and means
  `(a < b) && (b < c)`.
- `guard[c] else { ... }` does not open a scope around what follows it. The
  failure block must terminate on every path.

## `guard`

```text
guard[ok] else { return Err[...]; };
// the rest of the function runs only when ok is true
```

- `guard` is the early-exit form of an `if`. It does not add an `else`
  branch around the rest of the block.
- The failure block must end with `return`, `break`, `continue`, or `halt`.
  Falling off its end is S057.
- A `guard` in a loop may `break` or `continue`. A `guard` in a function may
  `return`.
- The condition is checked exactly once.

## `match` as a statement

- `match` chooses one arm and runs it. It does not produce a value.
- An arm may be an expression with a `;`, a block, or a `return`. A block
  arm is a statement, so it cannot be assigned (S006).
- The arms are checked in order; the first matching arm runs.
- The match must be exhaustive. A union with every member covered needs no
  `_`; an integer match needs `_` or every value.
- A `match` on an enum with a payload binds the payload: `Node[a, b] => ...`.
- A match on a `bool` may use `true` and `false` as patterns.

## Loop control

- `break` leaves the innermost `limit` or `over`. It does not leave an `if`
  or a `match`.
- `continue` runs the loop's step, then tests the condition again. A `defer`
  registered in the pass runs before the step.
- A `return` inside a loop leaves the function and runs every enclosing
  scope's defers.
- `halt` leaves the process with status 1 and runs no defers.
- There is no loop label and no labeled break. Use a flag or a helper
  function for a nested exit.
- A loop whose condition is a compile-time `true` and whose body cannot
  `break` is not rejected; the compiler does not prove termination.

A range may run down:

```sigma run
use[std::io];

func main[] {
    over[j = 10 to 8 reverse] {
        io::out[j];
        if[j != 8] {
            io::out[" "];
        };
    };
    io::out["\n"];
}
```

```text expect=0
10 9 8
```

`reverse` swaps the step sign. The bounds are still inclusive for `to` and
half-open for `until`.

A range may also state its step:

```sigma run
use[std::io];

func main[] {
    over[i = 0 to 4 step 2] {
        io::out[i];
        if[i < 4] {
            io::out[" "];
        };
    };
    io::out["\n"];
}
```

```text expect=0
0 2 4
```

`step` must be a nonzero compile-time integer. A step larger than the range
runs once at the start value. `reverse` and `step` may be combined; the step
is then applied backwards.
