# `limit`: general-purpose loop

`limit` executes a block repeatedly while a condition holds. The number of
bracket groups after the keyword selects the form.

| Form | C equivalent | Meaning |
|---|---|---|
| `limit { }` | `for (;;)` | no condition; exits through `break` or `return` |
| `limit[c] { }` | `while (c)` | executes while `c` is true |
| `limit[c][step] { }` | `for (; c; step)` | as above, with a step after each iteration |
| `limit[init][c][step] { }` | `for (init; c; step)` | as above, with a loop variable |

With one or two groups, the first group is the condition.

## Conditional form

```sigma run title="A conditional loop"
use[std::io];

func main[] {
    mut n = 100;
    mut halvings = 0;
    limit[n > 1] {
        set n = n / 2;
        set halvings += 1;
    };
    io::print[halvings, "\n"];
}
```

```text expect=0
6
```

Semantics:

1. Evaluate the condition. If it is false, the loop ends.
2. Execute the body.
3. Continue at 1.

The condition is evaluated before each iteration, so the body may execute zero
times. The condition must be of type `bool`; an integer condition is S004.

## Step

The second group is an assignment executed after each iteration:

```sigma run title="Condition and step"
use[std::io];

func main[] {
    mut rest = 17;
    limit[rest > 0][rest -= 5] {
        io::print[rest, " "];
    };
    io::print["then ", rest, "\n"];
}
```

```text expect=0
17 12 7 2 then -3
```

The loop variable of this form is declared outside the loop and remains in
scope after it.

The init and step groups hold an assignment without `set`. Writing `set` in
them is a syntax error. A step that is not an assignment, such as a call, is
S006.

## Loop variable

The first of three groups declares a mutable variable that is scoped to the
loop:

```sigma run title="The three-group form"
use[std::io];

func main[] {
    limit[i = 1][i < 100][i *= 3] {
        io::print[i, " "];
    };
    io::print["\n"];
}
```

```text expect=0
1 3 9 27 81 
```

The order of evaluation is:

```text
init
condition ── false ──> done
  │ true
block
step
  └──> condition
```

- The declaration `i = 1` is shorthand for `mut i = 1`.
- The variable is not visible after the loop (C020). When its final value is
  required, declare it before the loop and use the two-group form.
- The init group must not be empty. `limit[][c][step]` is rejected, and the
  diagnostic names the two-group form.

For a range with a constant increment, [`over`](over.md) is preferred: its index
is immutable and its bound is evaluated once. The three-group form is used for
other steps, such as `i *= 3`, and for bounds that change during the loop.

## Unconditional form

A `limit` without groups ends only through `break` or `return`. It is used when
the exit condition is determined within the body:

```sigma run title="An unconditional loop"
use[std::io];

func first_square_above[floor: i64] return[i64] {
    mut n = 0;
    limit {
        set n += 1;
        if[n * n > floor] { return n * n; };
    };
}

func main[] {
    io::print[first_square_above[50], "\n"];
}
```

```text expect=0
64
```

A function whose last statement is an unconditional loop without a `break` does
not require a `return` after it.

## `break` and `continue`

`break` transfers control to the statement after the loop. `continue` ends the
current iteration; the step executes and the condition is evaluated again.

```sigma run title="continue executes the step"
use[std::io];

func main[] {
    limit[i = 0][i < 6][i += 1] {
        if[i % 2 == 1] { continue; };
        io::print[i, " "];
    };
    io::print["\n"];
}
```

```text expect=0
0 2 4 
```

In the single-group form there is no step, and a `continue` that precedes the
update of the loop variable results in a loop that does not terminate:

```text
mut i = 0;
limit[i < 6] {
    if[i % 2 == 1] { continue; };   // i is not updated
    set i += 1;
};
```

Both statements apply to the innermost enclosing loop. Outside a loop they are
S010. Sigma has no loop labels. Nested loops are left together by placing them
in a function and returning from it:

```sigma run title="Leaving nested loops"
use[std::io];

func find_pair[xs: slice[i64], sum: i64] return[?i64] {
    limit[i = 0][i < xs.len as i64][i += 1] {
        limit[j = i + 1][j < xs.len as i64][j += 1] {
            if[xs[i] + xs[j] == sum] { return i * 10 + j; };
        };
    };
    return null;
}

func main[] {
    expr xs: array[i64, 4] = [3, 5, 9, 1];
    io::print[find_pair[xs[..], 10] catch[-1], "\n"];
}
```

```text expect=0
23
```

## Conditions with side effects

The condition is an ordinary expression and may call a function that changes
state. The call is made once per iteration:

```sigma run title="A condition with a side effect"
use[std::io];

store Countdown {
    mut left: i64;
    op next[self: Countdown] return[bool] {
        if[self.left == 0] { return false; };
        set self.left -= 1;
        return true;
    }
}

func main[] {
    mut c = Countdown[left = 3];
    limit[c.next[]] { io::print[c.left, " "]; };
    io::print["\n"];
}
```

```text expect=0
2 1 0 
```

The iterators of the standard library follow this pattern:
`limit[it.next[]] { ... }` visits the entries of a
[hash map](../std/collections.md#std-collections-hashmap). A condition
whose value does not change during the loop should be computed before it.

## Loop invariants

An `inv` clause between the groups and the body states a condition that holds
on entry and after every iteration:

```sigma run title="Loop invariants"
use[std::io];

func main[] {
    mut low = 0;
    mut high = 100;
    expr secret = 37;
    limit[high - low > 1]
    inv[low <= secret]
    inv[secret < high]
    {
        expr middle = (low + high) / 2;
        if[middle <= secret] { set low = middle; } else { set high = middle; };
    };
    io::print[low, "\n"];
}
```

```text expect=0
37
```

The example is a binary search. The invariants bound the position of `secret`
and establish the result when the loop ends. An invariant that the compiler
cannot prove is checked at run time, and a violation traps R011. See
[Contracts](contracts.md).

## Diagnostics

| Source | Result |
|---|---|
| `limit[n] { }` where `n` is an integer | S004 |
| `limit[c][set i += 1]` | syntax error |
| `limit[c][next[]]` | S006 |
| use of the loop variable after the loop | C020 |
| `limit[][c][step]` | P001 |

A condition of the form `i != 10` does not terminate the loop if the step passes
over the value. An ordering comparison is preferred.

> **Lowering.** `limit` becomes a condition block, a body block, a step block,
> and a back edge. There is no iterator object. A proved invariant emits no code.

Reference: [Control flow](../statements/control-flow.md).
