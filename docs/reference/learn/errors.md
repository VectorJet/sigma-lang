# Error handling

A function that can fail declares this in its result type. An error is a value that
the function returns. Sigma has no exceptions.

## Returning an error

`errset` declares a set of errors. `T!E` is the type of values that are either a `T` or
an error from `E`:

```sigma run title="A function that can fail"
use[std::io];

errset AgeError { Negative; TooLarge; }

func check_age[n: i64] return[i64!AgeError] {
    if[n < 0] { return Err[AgeError.Negative]; };
    if[n > 150] { return Err[AgeError.TooLarge]; };
    return Ok[n];
}

func main[] {
    match check_age[200] {
        Ok[age] => io::print["age ", age, "\n"],
        Err[e] => io::print["bad age: ", @tagName[e], "\n"],
    };
}
```

```text expect=0
bad age: TooLarge
```

## Propagation

`?` yields the value of a successful result. If the result is an error, the enclosing
function returns that error:

```sigma run title="Propagation with ?"
use[std::io];
use[std::core::strings];

func add_text[a: str, b: str] return[i64!strings::ParseError] {
    expr x = strings::parse_i64[a]?;
    expr y = strings::parse_i64[b]?;
    return Ok[x + y];
}

func show[a: str, b: str] {
    match add_text[a, b] {
        Ok[sum] => io::print[sum, "\n"],
        Err[e] => io::print["error: ", @tagName[e], "\n"],
    };
}

func main[] {
    show["40", "2"];
    show["40", "two"];
}
```

```text expect=0
42
error: InvalidDigit
```

`T!_` instructs the compiler to infer the error set from the body.

## Recovery

`catch` replaces an error with a value:

```sigma run title="Recovering with catch"
use[std::io];
use[std::core::strings];

func main[] {
    expr port = strings::parse_i64["80a"] catch[8080];
    expr size = strings::parse_i64["x"] catch[e] {
        io::print["using 1: ", @tagName[e], "\n"];
        1
    };
    io::print[port, " ", size, "\n"];
}
```

```text expect=0
using 1: InvalidDigit
8080 1
```

`catch[v]` supplies a constant. `catch[e] { ... }` executes a block in which the error
is bound to `e`; the last expression of the block is the value.

## Errors in `main`

`main` may return an error. The program then writes the error and the locations
through which it was propagated to standard error, and exits with status 1:

```sigma run title="main returns an error"
use[std::io];
use[std::core::strings];

func main[] return[i64!_] {
    io::print["starting\n"];
    expr n = strings::parse_i64["12x"]?;
    io::print["never printed ", n, "\n"];
    return Ok[0];
}
```

```text expect=1
starting
```

The example shows standard output only.

## Cleanup

`defer` registers a statement that executes when the enclosing block is left, by any
exit:

```sigma run title="defer"
use[std::io];

func work[fail: bool] return[i64!str] {
    io::print["open\n"];
    defer io::print["close\n"];
    if[fail] { return Err["broken"]; };
    io::print["work\n"];
    return Ok[0];
}

func main[] {
    work[false] catch[_] { 0 };
    work[true] catch[_] { 0 };
}
```

```text expect=0
open
work
close
open
close
```

## Errors and traps

An error represents a condition that can occur in a correct program, such as invalid
input. A trap, such as an index out of range, represents a defect in the program and
terminates it.

## Exercises

1. Write `parse_pair[s: str]` for text of the form `"3,4"`. Use `strings::find`, and
   declare an `errset` for a missing comma.
2. Remove a `?` from an example and examine the diagnostic.

In depth: [`T!E`, `?` and `catch`](../concepts/result.md),
[`defer` and `errdefer`](../concepts/defer.md).
Reference: [Errors](../correctness/errors.md),
[Defer](../statements/defer.md).
Next: [Memory](memory.md)
