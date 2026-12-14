# Compile time

`const` declares a compile-time value. A pure function called with compile-time
arguments folds during checking. `@typeInfo[T]` reads a type's size,
alignment, kind, and family. Compile-time code adds
nothing to the program at run time.

## Syntax

```text
const     := "const" name [ ":" type ] "=" expr ";"
comptime  := "comptime" block
typeinfo  := "@typeInfo" "[" type "]" "." ( "size" | "align" | "kind" | "family" | "name" )
```

## Rules

- A `const` initializer must fold to a compile-time value (CTV). A dependence
  on runtime state is S052.
- Array lengths and integer widths accept any CTV integer:
  `array[u8, 1 << 10]`, `u[2 * 13]`.
- A pure function folds when all arguments are CTVs. Recursion is allowed up
  to the CTE depth cap; exceeding it is S053.
- `@typeInfo[i64].size` is the size in bytes. `align` is the alignment.
  `family` is the meta-type (`num`, `word`, `logical`, ...).
- Types are not values. A type can appear only in a type position or in a
  compile-time construct that consumes it.

## Example

```sigma run title="Constants sized at compile time"
use[std::io];

func square[x: i64] return[i64] {
    return x * x;
}

const SIDE: i64 = square[4];

func main[] {
    mut buf: array[u8, SIDE];
    io::print[len[buf], " ", @typeInfo[i64].size, "\n"];
}
```

```text expect=0
16 8
```

> **Lowering.** A folded `const` is written into the module interface as a
> literal; importers never re-run its initializer. `array[u8, 16]` is inline
> storage. A `const` used at runtime is emitted in `.data` (or as an immediate
> when it fits), never computed again.

## Where compile-time execution runs

| Context | What is folded |
|---|---|
| `const` initializer | the whole initializer |
| array dimension | the integer expression |
| generic type argument | the type argument |
| pure call with CTV arguments | the callee body |
| `if` on a CTV condition | the chosen branch only |
| `match` on a CTV union | the chosen arm only |
| `@fits[T][v]` | the range proof |
| `@comptime` block | the block |

A value that cannot fold in one of these contexts is an error: P031 for a
dimension, S052 for a `const` initializer, S053 for an exceeded limit.

## Limits

- The interpreter caps recursion at 1024 by default (`-Z cte-depth=N`).
- It charges operations to a budget per module, 10,000,000 by default
  (`-Z cte-ops=N`). Exceeding either cap is S053, which names the module and
  the evaluation.
- A loop must be bounded and provable. Mutation is allowed in a `@comptime`
  function, not in a plain pure fold.
- The result of a `const` is written to the module interface as a literal.
  An importer does not re-run the evaluation.
- Compile-time work happens again only when the defining module is
  recompiled.

## Materialization

A compile-time value is stored in the module interface, so an importer
reads a literal and does not re-evaluate the expression.

- An integer, float, bool, or char becomes an immediate or a constant.
- A `str` becomes a `.rodata` block with its length.
- An array or store becomes a `.data` or `.rodata` block with its layout.
- A function or closure value is not a compile-time value; `addr[f]` is a
  runtime address.
- A type is erased after checking. `@typeInfo` reads it; nothing is emitted.

## Symbolic values

A `sym` value stands for a runtime value during checking. A pure function
applied to a `sym` is not folded; it stays in the program and is evaluated
when the value exists.

- Symbolic arithmetic simplifies `x + 0` to `x`, but does not compute `x * 2`.
- A branch on a `sym` condition stays a runtime branch; both arms are
  checked.
- Materializing a `sym` into a constant is an error (S052): the value is not
  known at compile time.

`@eval[g, x = v, ...]` materializes a formula. Each binding gives one free
variable of `g` a value. If every variable is bound to a constant, the result
folds to a compile-time value; otherwise it lowers to ordinary instructions.

```sigma run title="Evaluating a formula at run time"
use[std::io];

expr f: sym = x^2 + 3*x + 1;
expr g: sym = grad[f wrt x];

func main[] {
    const k: i64 = @eval[g, x = 2];
    mut t: i64 = 5;
    io::print[k, " ", @eval[g, x = t], "\n"];
}
```

```text expect=0
7 13
```

- A formula may be written in place: `@eval[x^2, x = 3]`.
- A free variable with no binding is S052.
- The `sym` graph is compile-time data. It has no runtime layout, so it
  cannot be stored, passed as a value, or returned from a runtime function.

## Diagnostics

| Code | Meaning |
|---|---|
| S052 | the expression cannot be evaluated at compile time |
| S053 | the evaluation exceeded a limit |
| S060 | a `@comptime` function needed a runtime value |
| P031 | an array dimension is not a compile-time integer |

- A limit report names the module and the evaluation, and gives the limit
  that was hit (depth or operations).
- `-Z cte-depth=N` and `-Z cte-ops=N` raise the caps for a build that needs
  more compile-time work.
- A fold that loops forever is stopped by the operation budget; it is not a
  compiler hang.
