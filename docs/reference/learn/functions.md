# Functions

A function has a name, a list of parameters, and optionally a result.

## Parameters and results

Each parameter has a type. `return[T]` after the parameter list declares the type of
the result:

```sigma run title="A function with a result"
use[std::io];

func area[width: i64, height: i64] return[i64] {
    return width * height;
}

func main[] {
    expr a = area[3, 4];
    io::print[a, " ", area[a, 2], "\n"];
}
```

```text expect=0
12 24
```

A function without `return[T]` has no result. Functions may be declared in any
order; a call may precede the declaration.

Sigma has neither default arguments nor overloading. A call supplies every
argument, in order.

## Implicit return

A final expression without a semicolon is the result of the function:

```sigma run title="Implicit return"
use[std::io];

func square[x: i64] return[i64] { x * x }

func main[] {
    io::print[square[square[3]], "\n"];
}
```

```text expect=0
81
```

## Several results

A tuple combines values without declaring a type. Its elements are accessed by
position:

```sigma run title="Returning a tuple"
use[std::io];

func divide[a: i64, b: i64] return[tuple[i64, i64]] {
    return (a / b, a % b);
}

func main[] {
    expr r = divide[17, 5];
    io::print[r[0], " remainder ", r[1], "\n"];
}
```

```text expect=0
3 remainder 2
```

A [store](stores.md) is preferred where the elements should have names.

## Recursion

```sigma run title="Recursion"
use[std::io];

func factorial[n: i64] return[i64] {
    if[n <= 1] { return 1; };
    return n * factorial[n - 1];
}

func main[] {
    io::print[factorial[5], " ", factorial[20], "\n"];
}
```

```text expect=0
120 2432902008176640000
```

`factorial[21]` is not representable in an `i64`. The program terminates with an
overflow trap.

## Constants

A `const` is evaluated at compile time. Its initializer may call an ordinary
function:

```sigma run title="A constant from a function"
use[std::io];

func minutes[hours: i64] return[i64] { hours * 60 }

const DAY: i64 = minutes[24];

func main[] {
    io::print[DAY, "\n"];
}
```

```text expect=0
1440
```

## Exercises

1. Write `celsius[f: f64] return[f64]` and print the result for 212 °F.
2. After the next chapter, write `min_max[a: i64, b: i64]`, which returns the
   smaller and the larger value as a tuple.

Reference: [Functions](../functions/functions.md),
[Compile time](../comptime/comptime.md).
Next: [Control flow](control-flow.md)
