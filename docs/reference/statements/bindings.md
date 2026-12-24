# Bindings

`expr` binds a name to a value. `mut` binds a name to mutable storage. `set`
is the only way to change storage.

Detailed description: [`expr`, `mut`, `const` and `set`](../concepts/names.md).

## Syntax

```text
binding   := ( "expr" | "mut" ) name [ ":" type ] [ "=" expr ] ";"
assign    := "set" place ( "=" | "+=" | "-=" | "*=" | "/=" | "%=" ) expr ";"
```

## Rules

- A binding's type comes from its annotation, or from its initializer.
  A binding with neither is an error.
- `expr` is immutable. Assigning to it is S009.
- `mut` storage is writable with `set`, and only from a scope that can see it.
- `set` evaluates the right side fully before it writes, then writes once.
- Compound assignment (`+=`, `-=`, `*=`, `/=`, `%=`) reads, applies, and
  writes the place once.
- A block `{ ... }` is a scope. A name declared inside is not visible after
  the block.

## Example

```sigma run title="Fixed and mutable bindings"
use[std::io];

func main[] {
    expr fixed: i64 = 7;
    mut n: i64 = 3;
    set n += fixed;
    set n *= 2;
    io::print[n, "\n"];
}
```

```text expect=0
20
```

> **Lowering.** A local is an `alloca` slot that the backend promotes to a
> register when its address is never taken. An immutable `expr` whose value
> folds at compile time has no slot at all: later uses read the constant.

## Places

`set` writes a place. A place is one of:

| Place | Example | Requirement |
|---|---|---|
| local | `set n = 2` | the binding is `mut` |
| global | `set G = 2` | the global is `mut` |
| field | `set p.x = 2` | the field is `mut` |
| array element | `set xs[i] = 2` | `xs` is `mut`, `i` in range |
| slice element | `set s[i] = 2` | `s` is `mut slice[T]` |
| dereference | `set deref[p] = 2` | the pointee is writable |

- A `set` evaluates the right side fully, then resolves the place, then
  writes once.
- Compound assignment reads the place, applies the operator, and writes it.
  The place is evaluated once.
- `const` cannot be a place. An immutable `expr` cannot be a place.
- A binding without an initializer needs a type: `mut n: i64;`. The value is
  not defined until it is assigned. The compiler does not report every read that
  comes too early.
- A global `expr` is initialized before `main`. A `const` has no storage.
- Shadowing is allowed in an inner scope. It creates a new slot; the outer
  binding is unchanged.

## Declaration forms

| Form | Storage | May change | Initializer |
|---|---|---|---|
| `const x = e;` | none | no | required, compile-time |
| `expr x = e;` | slot or none | no | required |
| `mut x = e;` | slot | yes | required |
| `mut x: T;` | slot | yes | none; assign before read |
| `expr G = e;` at module scope | static | no | required |
| `mut G = e;` at module scope | static | yes | required |

- `const` has no address; `addr[CONST]` is C020.
- `expr` with a compile-time initializer may have no slot at all.
- `mut x: T;` is uninitialized. It must be assigned on every path before it is read.
- A global initializer runs before `main`. A `const` initializer runs during
  checking.
- A parameter is an immutable binding. Reassigning it needs a local `mut`
  copy.
- A `match` arm binding is immutable. A `defer` reads a
  binding when it runs.

## Compound assignment

| Form | Meaning |
|---|---|
| `set x = e;` | write once |
| `set x += e;` | `x = x + e`, checked |
| `set x -= e;` | `x = x - e`, checked |
| `set x *= e;` | `x = x * e`, checked |
| `set x /= e;` | `x = x / e`, traps on zero |
| `set x %= e;` | `x = x % e`, traps on zero |
| `set x &= e;` | bitwise and |
| `set x \|= e;` | bitwise or |
| `set x ^^= e;` | bitwise xor |
| `set x <<= n;` | shift left |
| `set x >>= n;` | shift right |

- The place is evaluated once. `set a[i()] += 1` calls `i` once.
- The read and the write happen as one operation; no other statement runs
  between them.
- A wrapping or saturating assignment is written `set x +%= e;` or
  `set x +|= e;`, matching the operator.
