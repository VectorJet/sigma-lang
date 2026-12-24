# `expr`, `mut`, `const` and `set`

A binding associates a name with a value. Sigma has three binding forms, which
differ in when the value is determined and whether it may change. `set` is the
only statement that changes a stored value.

| Form | Value determined | Mutable | Storage |
|---|---|---|---|
| `const` | at compile time | no | none |
| `expr` | when the statement executes | no | if required |
| `mut` | when the statement executes | yes, through `set` | yes |

## `expr`

`expr` binds a name to the result of an expression. The binding cannot be
changed for the rest of its scope.

```sigma run title="Immutable bindings"
use[std::io];

func main[] {
    expr price = 250;
    expr count = 3;
    expr total = price * count;
    expr shipping = match total > 500 { true => 0, false => 40 };
    io::print[total + shipping, "\n"];
}
```

```text expect=0
750
```

The initializer may depend on run-time state, such as input. `expr` states that
the binding does not change; it does not state that the value is known at
compile time.

## `mut` and `set`

`mut` declares mutable storage. A counter, an accumulator, and a buffer are
typical uses.

```sigma run title="Mutable bindings"
use[std::io];

func main[] {
    expr xs: array[i64, 5] = [4, 8, 1, 9, 3];
    mut largest = xs[0];
    mut sum = 0;
    over[i = 0 until xs.len] {
        set sum += xs[i];
        if[xs[i] > largest] { set largest = xs[i]; };
    };
    io::print["largest ", largest, ", sum ", sum, "\n"];
}
```

```text expect=0
largest 9, sum 25
```

An assignment is a statement introduced by `set`. An `=` in an expression
position is a syntax error, so `if[a = b]` is rejected.

The compound forms are `+=`, `-=`, `*=`, `/=`, `%=`, `&=`, `|=`, `^^=`, `<<=`,
and `>>=`. A compound assignment evaluates its place once:
`set xs[next[]] += 1` calls `next` once.

## Places

The left side of `set` is a place, an expression that denotes storage.

| Place | Requirement |
|---|---|
| `set n = 1;` | `n` is declared `mut` |
| `set p.x = 1;` | the field `x` is declared `mut` |
| `set xs[i] = 1;` | `xs` is a `mut` array or a `mut slice` |
| `set deref[p] = 1;` | `p` is a pointer |

For a store field the declaration of the field decides, and the declaration of
the variable does not. See [`store`](store.md#field-mutability).

## `const`

A `const` is evaluated by the compiler and has no storage. Its initializer may
call functions if every operand is a compile-time value:

```sigma run title="Constants"
use[std::io];

const KIB: i64 = 1024;
const LIMIT: i64 = 4 * KIB;

func rounded[n: i64] return[i64] {
    return (n + 7) / 8 * 8;
}

const SLOTS: i64 = rounded[29];

func main[] {
    mut table: array[u8, SLOTS];
    set table[0] = 1;
    io::print[LIMIT, " ", table.len, "\n"];
}
```

```text expect=0
4096 32
```

A `const` may be used where a compile-time value is required, such as an array
length. An `expr` may not. [Compile time](comptime.md) describes the evaluation.

## Type annotations

The type of a binding is the type of its initializer unless an annotation is
given. An annotation is required when there is no initializer.

```sigma run title="Inferred and annotated types"
use[std::io];

func main[] {
    expr a = 1;             // i64
    expr b = 1.5;           // f64
    expr small: u8 = 200;   // chosen
    mut later: i64;         // no value yet
    if[a > 0] { set later = 10; } else { set later = 20; };
    io::print[a, " ", b, " ", small, " ", later, "\n"];
}
```

```text expect=0
1 1.5 200 10
```

A `mut` without an initializer must be assigned on every path before it is
read. The compiler does not report every violation of this rule.

## Scope

A binding is visible from its declaration to the end of the enclosing block. A
declaration of the same name in an inner block creates a separate binding and
leaves the outer one unchanged:

```sigma run title="Shadowing"
use[std::io];

func main[] {
    expr n = 1;
    {
        expr n = 2;
        io::print["inside ", n, "\n"];
    };
    io::print["outside ", n, "\n"];
}
```

```text expect=0
inside 2
outside 1
```

## Module scope

`const`, `expr`, and `mut` may be declared at the top level of a module. An
`expr` or `mut` at module scope is initialized before `main`.

A function that reads or writes a module-level `mut` has the effect `state` and
cannot be [`isolated`](isolated.md).

## Diagnostics

| Source | Diagnostic | Correction |
|---|---|---|
| `n = 2;` | P001 | `set n = 2;` |
| `set n = 2;` where `n` is an `expr` | S009 | declare `mut n` |
| `const K = f[];` where `f` depends on run-time state | S052 or S054 | `expr k = f[];` |
| `set p += 1;` where `p` is a parameter | S009 | copy into a `mut` binding |

Reference: [Bindings](../statements/bindings.md),
[Scopes](../statements/scopes.md).
