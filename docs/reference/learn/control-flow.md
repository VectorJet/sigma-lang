# Control flow

`if` and `match` select between alternatives. `over` and `limit` repeat a block.
`guard` leaves a block if a condition does not hold.

## `if`

```sigma run title="if, elif, else"
use[std::io];

func sign[n: i64] return[str] {
    if[n > 0] {
        return "positive";
    } elif[n < 0] {
        return "negative";
    };
    return "zero";
}

func main[] {
    io::print[sign[5], " ", sign[-5], " ", sign[0], "\n"];
}
```

```text expect=0
positive negative zero
```

The condition must be of type `bool`; an integer condition is an error. Conditions
are combined with `&&`, `||`, and `!`.

## `match`

`match` compares a value with a list of patterns. Unlike `if`, it may be used as an
expression:

```sigma run title="match as an expression"
use[std::io];

func grade[points: i64] return[str] {
    return match points {
        90..100 => "excellent",
        70..89 => "good",
        50 | 60 => "just enough",
        _ => "try again",
    };
}

func main[] {
    io::print[grade[95], ", ", grade[60], ", ", grade[12], "\n"];
}
```

```text expect=0
excellent, just enough, try again
```

`a..b` is an inclusive range, `|` separates alternatives, and `_` matches every
remaining value. The arms must cover all values of the type.

## `over`

`over` iterates over a range of integers. `until` excludes the upper bound, and `to`
includes it:

```sigma run title="Ranges"
use[std::io];

func main[] {
    over[i = 0 until 4] { io::print[i, " "]; };
    over[i = 1 to 4] { io::print[i, " "]; };
    io::print["\n"];
    over[i = 0 to 20 step 5] { io::print[i, " "]; };
    over[i = 3 to 1 reverse] { io::print[i, " "]; };
    io::print["\n"];
}
```

```text expect=0
0 1 2 3 1 2 3 4 
0 5 10 15 20 3 2 1 
```

## `limit`

`limit[condition]` executes its block while the condition holds. `limit` without a
condition executes until the block is left:

```sigma run title="Loops with a condition"
use[std::io];

func main[] {
    mut n = 27;
    mut steps = 0;
    limit[n != 1] {
        if[n % 2 == 0] {
            set n = n / 2;
        } else {
            set n = 3 * n + 1;
        };
        set steps += 1;
    };
    io::print[steps, " steps\n"];

    mut power = 1;
    limit {
        set power *= 2;
        if[power > 1000] { break; };
    };
    io::print[power, "\n"];
}
```

```text expect=0
111 steps
1024
```

`break` leaves the loop. `continue` starts the next iteration.

## `guard`

`guard` states a condition that the following statements require. If the condition is
false, the `else` block must leave the function or the loop:

```sigma run title="guard"
use[std::io];

func percent[part: i64, whole: i64] return[i64] {
    guard[whole != 0] else { return 0; };
    return part * 100 / whole;
}

func main[] {
    io::print[percent[1, 4], " ", percent[1, 0], "\n"];
}
```

```text expect=0
25 0
```

## Exercises

1. Print the integers 1 to 20. Replace multiples of 3 with `fizz`, multiples of 5
   with `buzz`, and multiples of both with `fizzbuzz`.
2. Write `is_prime` and print the first ten primes.

In depth: [`limit`](../concepts/limit.md),
[`over`](../concepts/over.md),
[`guard`](../concepts/guard.md),
[`match`](../concepts/match.md).
Reference: [Control flow](../statements/control-flow.md),
[Patterns](../statements/patterns.md).
Next: [Arrays and text](arrays-text.md)
