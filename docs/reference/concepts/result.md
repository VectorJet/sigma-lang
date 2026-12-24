# `T!E`, `?` and `catch`: error handling

A function that can fail returns `T!E`: a value of type `T` or an error of type
`E`. The error is an ordinary return value. Sigma has no exceptions, and an error
leaves a function only through `return` or `?`.

## Error sets and results

An `errset` declares a set of named errors. `Ok[v]` and `Err[e]` construct a
result, and `match` selects between them:

```sigma run title="Constructing and matching a result"
use[std::io];

errset PinError { TooShort; NotADigit; }

func parse_pin[s: str] return[i64!PinError] {
    guard[s.len >= 4] else { return Err[PinError.TooShort]; };
    mut n = 0;
    over[i = 0 until s.len] {
        guard[s[i] >= b'0' && s[i] <= b'9'] else { return Err[PinError.NotADigit]; };
        set n = n * 10 + (s[i] - b'0') as i64;
    };
    return Ok[n];
}

func main[] {
    expr inputs: array[str, 3] = ["4711", "12", "12a4"];
    over[i = 0 until inputs.len] {
        match parse_pin[inputs[i]] {
            Ok[n] => io::print["pin ", n, "\n"],
            Err[e] => match e {
                TooShort => io::print["at least four digits, please\n"],
                NotADigit => io::print["only digits, please\n"],
            },
        };
    };
}
```

```text expect=0
pin 4711
at least four digits, please
only digits, please
```

A result is not implicitly converted to its value. The use of a result as a `T`
is S004 or S006.

## Propagation with `?`

`e?` evaluates to the `Ok` value of `e`. If `e` is an `Err`, the enclosing
function returns that error:

```sigma run title="Propagation"
use[std::io];

errset MathError { DivideByZero; }

func div[a: i64, b: i64] return[i64!MathError] {
    guard[b != 0] else { return Err[MathError.DivideByZero]; };
    return Ok[a / b];
}

func average_speed[km: i64, hours: i64, stops: i64] return[i64!MathError] {
    expr speed = div[km, hours]?;
    expr per_stop = div[speed, stops]?;
    return Ok[per_stop];
}

func main[] {
    io::print[average_speed[300, 3, 2] catch[-1], " "];
    io::print[average_speed[300, 0, 2] catch[-1], "\n"];
}
```

```text expect=0
50 -1
```

The statement `expr speed = div[km, hours]?;` is equivalent to:

```text
expr speed = match div[km, hours] {
    Ok[v] => v,
    Err[e] => { return Err[e]; },
};
```

The enclosing function must return a result whose error type includes the
propagated error; otherwise the use of `?` is S090.

## Recovery with `catch`

| Form | Semantics |
|---|---|
| `f[] catch[v]` | the value, or `v` for any error |
| `f[] catch[e] { ... }` | the value, or the result of the block with the error bound to `e` |
| `f[] catch[E.A => v, E.B => w]` | the value, or the fallback of the named error |

```sigma run title="Forms of catch"
use[std::io];

errset Net { Timeout; Refused; }

func fetch[n: i64] return[i64!Net] {
    return match n {
        0 => Err[Net.Timeout],
        1 => Err[Net.Refused],
        _ => Ok[n * 100],
    };
}

func main[] {
    expr a = fetch[0] catch[-1];

    expr b = fetch[1] catch[e] {
        io::print["warning: ", @tagName[e], "\n"];
        0
    };

    expr c = fetch[0] catch[Net.Timeout => 10, Net.Refused => 20];
    io::print[a, " ", b, " ", c, " ", fetch[5] catch[-1], "\n"];
}
```

```text expect=0
warning: Refused
-1 0 10 500
```

- The value of a `catch` block is its last expression, written without a
  semicolon. The block may instead leave the function.
- The list form must name every error of the set. In the current compiler, an
  error that is not named terminates the program with status 1. A `match`, or the
  block form, handles a subset and propagates the remainder.
- `catch[v]` discards the error. It should be used only where the reason for the
  failure is not relevant.

## Combined error sets

A function that propagates errors of several sets returns their union. The
parentheses are required:

```sigma run title="A union of error sets"
use[std::io];

errset ReadError { Missing; }
errset ParseError { BadNumber; }

func read[ok: bool] return[str!ReadError] {
    guard[ok] else { return Err[ReadError.Missing]; };
    return Ok["x9"];
}

func parse[s: str] return[i64!ParseError] {
    return Err[ParseError.BadNumber];
}

func load[ok: bool] return[i64!(ReadError | ParseError)] {
    expr text = read[ok]?;
    return Ok[parse[text]?];
}

func main[] {
    over[i = 0 to 1] {
        match load[i == 1] {
            Ok[n] => io::print[n, "\n"],
            Err[e] => match e {
                ReadError[r] => io::print["reading: ", @tagName[r], "\n"],
                ParseError[p] => io::print["parsing: ", @tagName[p], "\n"],
            },
        };
    };
}
```

```text expect=0
reading: Missing
parsing: BadNumber
```

A `match` on the combined error selects the set first and then the error within
it.

`T!_` instructs the compiler to infer the error type from the body. The inferred
type changes when the body changes, so a function that is part of an interface
should state its error type.

## Errors with payloads

The error type may be any type. A `store[enum]` with payloads represents errors
that carry data:

```sigma run title="Errors with payloads"
use[std::io];

store[enum] ConfigError {
    MissingKey[str];
    BadLine[i64];
}

func check[line: i64] return[i64!ConfigError] {
    if[line == 3] { return Err[ConfigError.BadLine[line]]; };
    if[line == 9] { return Err[ConfigError.MissingKey["port"]]; };
    return Ok[line];
}

func report[line: i64] {
    match check[line] {
        Ok[_] => io::print["fine\n"],
        Err[e] => match e {
            MissingKey[k] => io::print["no value for ", k, "\n"],
            BadLine[n] => io::print["cannot read line ", n, "\n"],
        },
    };
}

func main[] {
    report[1];
    report[3];
    report[9];
}
```

```text expect=0
fine
cannot read line 3
no value for port
```

## Cleanup on failure

`errdefer` registers a statement that runs when a scope is left with an error.
See [`defer`](defer.md#errdefer).

## Errors returned from `main`

`main` may return `i64!E` or `i64!_`. An error returned from `main` terminates the
program with status 1. The runtime writes the name of the error and the source
locations through which it was propagated to standard error.

## Errors, optionals, and traps

| Condition | Representation |
|---|---|
| a failure with a reason | `T!E` |
| the regular absence of a value | [`?T`](optional.md) |
| a violated precondition or invariant | [a contract](contracts.md), which traps |

A trap cannot be caught. It indicates a defect in the program.

## Diagnostics

| Source | Result |
|---|---|
| `f[] + 1` where `f` returns a result | S004 |
| `f[];` as a statement | accepted; the error is discarded |
| `?` in a function that does not return a result | S090 |
| `return v;` in a function that returns `T!E` | S006; `return Ok[v];` is required |

> **Lowering.** A result is a tagged union returned by value. `?` is a test of
> the tag and a branch.

Reference: [Errors](../correctness/errors.md).
