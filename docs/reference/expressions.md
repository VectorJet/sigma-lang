# Expressions

An expression produces a value or names a place. Every expression has a type,
a value category, and an evaluation phase. There are no expression statements
with side effects other than calls and assignments.

## Categories

| Axis | Values | Meaning |
|---|---|---|
| value category | l-value | names storage with an address |
| | r-value | produces a value with no address |
| purity | pure | no effect, may fold at compile time |
| | impure | writes state or performs I/O |
| phase | CTV | known and folded during checking |
| | RTV | computed by emitted code |

## Rules

- A literal, a constant, and `addr[global]` are compile-time r-values.
- A local binding, a field access, an array element, a slice element, and
  `deref[p]` are l-values. They can be the target of `set` and `addr`.
- Arithmetic, comparison, a call, and a cast produce r-values.
- A pure call with CTV arguments folds to a CTV. A pure call with RTV
  arguments emits code. An impure call always emits code.
- Evaluation is left to right for every binary operator. The left operand is
  fully evaluated, including its effects, before the right operand.
- `&&` and `||` are the only operators that may skip their right operand.
- A call's arguments are evaluated left to right, then the callee runs.
- An expression statement whose value is pure and unused is W026. Calls are
  allowed as statements; their result is discarded.
- `if` and `match` are statements. They have no value. A block arm is a
  statement, so it has no value (S006).
- A chained comparison `a < b < c` evaluates `b` once and means
  `(a < b) && (b < c)`.

## Places

A place is an expression with an address:

```text
name | place "." field | place "[" index "]" | deref[place] | addr[place]
```

`set` evaluates its right side first, then the place, then writes once.
Compound assignment reads the place, applies the operator, and writes the
same place; the place is evaluated once.

## Literals

| Literal | Type |
|---|---|
| `42` | `i64`, or the slot's integer type |
| `0x2A`, `0b1010` | integer |
| `1.5` | `f64`, or the slot's float type |
| `"text"` | `str` |
| `'Z'` | `char` |
| `b'Z'` | `u8` |
| `true`, `false` | `bool` |
| `null` | the slot's nullable type |

A literal in a typed slot must fit that type. A float literal may not be
used where an integer type is expected without `as`.

> **Lowering.** An l-value lowers to an address computation and a load or
> store. An r-value lowers to an SSA temporary. A folded expression produces
> no instructions. Evaluation order is fixed in the AST, so the backend never
> chooses a different order.
