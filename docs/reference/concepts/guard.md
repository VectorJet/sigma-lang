# `guard`: condition with mandatory exit

`guard` evaluates a condition and continues with the next statement if it is
true. Otherwise it executes the `else` block, which must leave the enclosing
block.

```text
guard[condition] else { exit };
```

## Semantics

1. Evaluate the condition once. It must be of type `bool`.
2. If it is true, continue after the `guard`.
3. If it is false, execute the `else` block.

Every path through the `else` block must end in `return`, `break`, `continue`,
or `halt`. A block that can fall through is rejected:

```text
guard[count > 0] else { io::print["no count\n"]; };

error[S088]: The guard's else block must terminate on every path
```

It follows that the condition holds for every statement after the `guard`,
until one of its operands is changed.

## Validation of arguments

A function that validates several conditions with nested `if` statements
separates each condition from its failure branch:

```text
if[count > 0] {
    if[total >= 0] {
        if[total % count == 0] {
            // body
        } else { return -3; };
    } else { return -2; };
} else { return -1; };
```

With `guard`, each condition stands beside its failure branch and the remaining
body is not nested:

```sigma run title="Validation with guard"
use[std::io];

func share[total: i64, count: i64] return[i64] {
    guard[count > 0] else { return -1; };
    guard[total >= 0] else { return -2; };
    guard[total % count == 0] else { return -3; };

    return total / count;
}

func main[] {
    io::print[share[12, 4], " ", share[12, 0], " ", share[-1, 2], " ", share[7, 2], "\n"];
}
```

```text expect=0
3 -1 -2 -3
```

`guard[c] else { return x; };` is equivalent to `if[!c] { return x; };` with two
differences: the condition is written in its positive form, and the compiler
verifies that the failure path exits.

## Returning an error

In a function that returns a [result](result.md), the failure path returns an
`Err`:

```sigma run title="guard with an error result"
use[std::io];

errset AgeError { Negative; TooOld; }

func check_age[n: i64] return[i64!AgeError] {
    guard[n >= 0] else { return Err[AgeError.Negative]; };
    guard[n <= 150] else { return Err[AgeError.TooOld]; };
    return Ok[n];
}

func main[] {
    expr ages: array[i64, 3] = [36, -4, 200];
    over[i = 0 until ages.len] {
        match check_age[ages[i]] {
            Ok[n] => io::print[n, " is fine\n"],
            Err[e] => io::print[ages[i], ": ", @tagName[e], "\n"],
        };
    };
}
```

```text expect=0
36 is fine
-4: Negative
200: TooOld
```

## In a loop

Within a loop, the `else` block may use `continue` to skip an element or `break`
to end the loop:

```sigma run title="guard in a loop"
use[std::io];

func main[] {
    expr readings: array[i64, 6] = [12, -1, 30, 7, 999, 5];
    mut sum = 0;
    over[i = 0 until readings.len] {
        expr r = readings[i];
        guard[r != 999] else { break; };     // end marker
        guard[r >= 0] else { continue; };    // missing reading
        set sum += r;
    };
    io::print[sum, "\n"];
}
```

```text expect=0
49
```

## Statements before the exit

The `else` block may contain further statements before the exit:

```sigma run title="Statements in the else block"
use[std::io];

func open_door[code: i64] {
    guard[code == 4711] else {
        io::print["wrong code\n"];
        return;
    };
    io::print["open\n"];
}

func main[] {
    open_door[1];
    open_door[4711];
}
```

```text expect=0
wrong code
open
```

[`defer`](defer.md) statements registered before the `guard` run when the `else`
block leaves their scope.

## Relation to other constructs

| Purpose | Construct |
|---|---|
| validate external input | `guard` |
| state an obligation of the caller | [`pre`](contracts.md) |
| extract the value of an optional or a result | [`match`](match.md) |

`guard` does not narrow a type. The value of an optional is extracted by a
`match` with an arm that returns:

```sigma run title="Extraction with an early return"
use[std::io];

func double_or_zero[x: ?i64] return[i64] {
    expr n = match x {
        i64[v] => v,
        null => { return 0; },
    };
    return n * 2;
}

func main[] {
    io::print[double_or_zero[21], " ", double_or_zero[null], "\n"];
}
```

```text expect=0
42 0
```

> **Lowering.** `guard` is a conditional branch, identical to that of the
> equivalent `if`.

Reference: [Control flow](../statements/control-flow.md).
