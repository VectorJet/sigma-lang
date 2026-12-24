# Values and bindings

This chapter covers the binding forms, the basic types, and integer and
floating-point arithmetic.

## Bindings

`expr` binds a name to a value that does not change. `mut` declares a variable, and
`set` assigns to it:

```sigma run title="expr, mut and set"
use[std::io];

func main[] {
    expr price = 30;
    mut total = 0;
    set total = total + price;
    set total += 5;
    io::print["total ", total, "\n"];
}
```

```text expect=0
total 35
```

`expr` is preferred unless the value must change. An assignment to an `expr`
binding and an assignment without `set` are compile-time errors.

## Types

Every value has a type that is determined at compile time. An annotation after the
name is optional when the type follows from the initializer:

```sigma run title="The basic types"
use[std::io];

func main[] {
    expr count: i64 = 12;
    expr small: u8 = 200;
    expr ratio: f64 = 2.5;
    expr ready: bool = true;
    expr letter: char = 'Z';
    expr word: str = "sigma";
    io::print[count, " ", small, " ", ratio, " ", ready, " ", letter, " ", word, "\n"];
}
```

```text expect=0
12 200 2.5 true Z sigma
```

| Type | Values |
|---|---|
| `i64` | signed 64-bit integers; the type of an integer literal by default |
| `i8` to `i128`, `u8` to `u128` | signed and unsigned integers of other widths |
| `f64`, `f32` | floating-point numbers; `f64` is the default |
| `bool` | `true` and `false` |
| `char` | a Unicode scalar value, written in single quotation marks |
| `str` | text, written in double quotation marks |

## Arithmetic

The arithmetic operators are `+`, `-`, `*`, `/`, and `%`. The operator `^` denotes
exponentiation. Integer division truncates.

```sigma run title="Integer and float arithmetic"
use[std::io];

func main[] {
    io::print[7 / 2, " ", 7 % 2, " ", 2 ^ 10, "\n"];
    io::print[7.0 / 2.0, "\n"];
}
```

```text expect=0
3 1 1024
3.5
```

Integer arithmetic is checked. A result that is not representable in its type
terminates the program:

```sigma run title="Overflow"
use[std::io];

func main[] {
    mut level: u8 = 250;
    io::print["before\n"];
    set level += 10;
    io::print["never printed\n"];
}
```

```text expect=10
before
```

The diagnostic is written to standard error and contains the source line. The exit
status is 10, which corresponds to the trap R010. The operators `+%`, `-%`, and
`*%` wrap instead.

## Conversions

An integer converts implicitly to a wider type of the same signedness, such as `u8`
to `u16`. Other conversions are written with `as` and are checked at run time:

```sigma run title="Converting with as"
use[std::io];

func main[] {
    expr small: u8 = 200;
    expr wide: u16 = small;
    expr signed = small as i64;
    expr whole = 7.9 as i64;
    io::print[wide, " ", signed, " ", whole, " ", 'A' as u32, "\n"];
}
```

```text expect=0
200 200 7 65
```

If `n` is 300, `n as u8` traps R013.

## Exercises

1. Compute the number of seconds in a year in a `mut` variable, with one
   multiplication per statement.
2. Declare the variable as `u16` and determine at which statement the program
   terminates.

In depth: [`expr`, `mut`, `const` and `set`](../concepts/names.md).
Reference: [Bindings](../statements/bindings.md),
[Integers](../types/integers.md), [Casting](../types/casting.md).
Next: [Functions](functions.md)
