# `const`, `@comptime` and `@typeInfo`: compile-time evaluation

The compiler can evaluate Sigma code during compilation. The result is a constant
in the compiled program, and the evaluated code is not executed at run time.

## Constant initializers

The initializer of a `const` may call ordinary functions. The compiler evaluates
the call if all arguments are compile-time values:

```sigma run title="A function evaluated at compile time"
use[std::io];

func factorial[n: i64] return[i64] {
    if[n <= 1] { return 1; };
    return n * factorial[n - 1];
}

const PERMUTATIONS: i64 = factorial[8];

func main[] {
    mut k = 3;
    set k += 1;
    io::print[PERMUTATIONS, " ", factorial[k], "\n"];
}
```

```text expect=0
40320 24
```

The same function may be called at run time. There is no separate language for
compile-time code.

## Required compile-time values

Some positions require a compile-time value. The length of an array is one:

```sigma run title="Computed array lengths"
use[std::io];

const WIDTH: i64 = 16;
const HEIGHT: i64 = 4;

func main[] {
    mut cells: array[u8, WIDTH * HEIGHT];
    set cells[5] = 1;
    io::print[cells.len, "\n"];
}
```

```text expect=0
64
```

A value that depends on run-time state is rejected in such a position:

```text
error[S052]: Compile-time evaluation depends on the run-time value of 'n'
```

## `@comptime` blocks and functions

A `@comptime` block may declare bindings and contain loops. Its value is the
operand of its `return`:

```sigma run title="A compile-time block"
use[std::io];

const POWERS: i64 = @comptime {
    mut sum = 0;
    limit[p = 1][p <= 1000][p *= 3] { set sum += p; };
    return sum;
};

func main[] {
    io::print[POWERS, "\n"];
}
```

```text expect=0
1093
```

A `@comptime func` is evaluated only at compile time and is not present in the
program:

```sigma run title="A compile-time function"
use[std::io];

@comptime func bits_for[max: i64] return[i64] {
    mut bits = 0;
    mut rest = max;
    limit[rest > 0][rest /= 2] { set bits += 1; };
    return bits;
}

const LEVELS: i64 = 200;

func main[] {
    io::print[bits_for[LEVELS], " bits, mask ", (1 << bits_for[LEVELS]) - 1, "\n"];
}
```

```text expect=0
8 bits, mask 255
```

The value of a block is a scalar. A block cannot return an array that it filled.

## Type information

| Expression | Value |
|---|---|
| `sizeof(T)`, `@typeInfo[T].size` | the size in bytes |
| `@typeInfo[T].family`, `typeof[T]` | the family of the type |
| `@maxVal[T]`, `@minVal[T]` | the range of an integer type |
| `@fits[T][n]` | whether `n` is representable in `T` |

A `match` on `typeof[T]` is resolved during instantiation. Only the selected arm
is compiled:

```sigma run title="Selection by type"
use[std::io];

func describe[T][x: T] {
    match typeof[T] {
        num => io::print["number of ", @typeInfo[T].size, " bytes: ", x, "\n"],
        word => io::print["text: ", x, "\n"],
        _ => io::print["something else\n"],
    };
}

func main[] {
    describe[5];
    describe[2 as u8];
    describe["hi"];
}
```

```text expect=0
number of 8 bytes: 5
number of 1 bytes: 2
text: hi
```

## Restrictions

- Code with effects cannot be evaluated at compile time (S054).
- An operand that depends on run-time state is S052.
- The number of evaluated operations is limited (S053). The option
  `-Z cte-ops=N` changes the limit.

Compile-time evaluation is intended for sizes, masks, limits, and the
verification of such values. The optimizer folds constant expressions in ordinary
code, so a `const` is not required for that purpose.

The generation of declarations is described in
[Metaprogramming](../comptime/metaprogramming.md) and
[Derive](../comptime/derive.md).

> **Lowering.** A `const` is emitted as an immediate operand or as static data.

Reference: [Compile time](../comptime/comptime.md),
[Meta-types](../functions/meta.md).
