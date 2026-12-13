# Compile-time blocks

`@comptime` marks a block or a function that runs during checking. A pure
function called with compile-time values folds without the marker.

## Syntax

```text
comptime-block := "@comptime" block
comptime-func  := "@comptime" "func" name ... block
const-expr     := "const" name ":" type "=" "@comptime" block ";"
```

## Rules

- A `@comptime` block is evaluated where it stands. Its `return` value is a
  compile-time value. It may declare locals, call pure functions, and run
  bounded loops.
- A `@comptime func` may contain `set` and loops that a plain pure function
  may not use during folding. It is still evaluated only at compile time.
- The evaluator has a recursion depth cap and an operation budget. Exceeding
  either is S053.
- `@comptime` cannot call an impure function, do I/O, or run an unbounded
  loop. Those are S052/S053.
- A block used as a type dimension must produce an integer:
  `array[u8, @comptime { return 2 + 2; }]`.
- A compile-time value used at run time is materialized once as data or an
  immediate. It is not computed again.
- `@comptime` is not a runtime feature and leaves no function in the output.

## Example

```sigma run title="Compile-time functions and blocks"
use[std::io];

@comptime func tri[n: i64] return[i64] {
    mut acc: i64 = 0;
    over[i = 1 to n] {
        set acc += i;
    };
    return acc;
}

const SUM: i64 = @comptime {
    mut acc: i64 = 0;
    limit[i = 1][i <= 4][i += 1] {
        set acc += i;
    };
    return acc;
};

func main[] {
    io::print[tri[4], " ", SUM, " ", @fits[u8][255], "\n"];
}
```

```text expect=0
10 10 true
```

> **Lowering.** A `@comptime` block produces a value, not code. A `const`
> from one appears in the module interface as a literal. An array sized by
> one has a fixed size before lowering.
